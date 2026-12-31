import Foundation
import ImageIO
import SQLite3

/// Recall's memory: one row per capture of a window (when, which app, its title, address and
/// text, what Vision saw, MobileCLIP's vector and a small picture), in a SQLite database with a
/// full-text index over the words. Application Support/NotchApp/Recall; nothing leaves the Mac.
final class RecallStore: @unchecked Sendable {
    static let shared = RecallStore()

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NotchApp/Recall", isDirectory: true)
    static let frames = folder.appendingPathComponent("Frames", isDirectory: true)
    /// The app decides this, not a setting: past it, the oldest captures go first.
    static let diskBudget: Int64 = 2_000_000_000

    struct Capture: Sendable {
        var time = Date()
        var bundleID: String?
        var appName: String?
        var title: String?
        /// The page's address, or the document's path.
        var location: String?
        var text = ""
        var labels: [String] = []
        var vector: [Float]?
        /// The picture's file name inside `frames`.
        var thumbnail: String?
        var bytes: Int64 = 0
    }

    struct Hit: Sendable, Identifiable {
        let id: Int64
        let time: Date
        let bundleID: String?
        let appName: String?
        let title: String?
        let location: String?
        let snippet: String
        /// FTS5's BM25 (lower is better; 0 when no words were searched).
        let bm25: Double
        let vector: [Float]?
        /// The picture's file name inside `frames` (sealed); opened only for the hits shown.
        let thumb: String?
    }

    private var db: OpaquePointer?
    private let lock = NSLock()
    private static let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let file: URL

    /// `file` is for tests (a database in the temporary folder); the app has one, `shared`.
    init(file: URL = RecallStore.folder.appendingPathComponent("recall.sqlite")) {
        self.file = file
    }

    /// Opens the database; `create` makes it when there's none yet (reading never does).
    /// False when there's nothing to open, or SQLite can't.
    @discardableResult
    func open(create: Bool = false) -> Bool {
        lock.withLock {
            if db != nil { return true }
            let fm = FileManager.default
            guard create || fm.fileExists(atPath: file.path) else { return false }
            try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let path = file.path
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
                sqlite3_close(db); db = nil
                return false
            }
            // A damaged file opens all the same, and then every save fails without a word: it's set aside,
            // and Recall starts a new one.
            if isDamaged {
                sqlite3_close(db); db = nil
                let kept = SavedData.setAside(file)
                for suffix in ["-wal", "-shm"] where fm.fileExists(atPath: path + suffix) { _ = SavedData.setAside(URL(fileURLWithPath: path + suffix)) }
                SavedData.tell("Recall's history couldn't be read", kept: kept)
                guard create, kept != nil,
                      sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
                    sqlite3_close(db); db = nil
                    return false
                }
            }
            sqlite3_busy_timeout(db, 500)
            for suffix in ["", "-wal", "-shm"] {
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path + suffix)
            }
            // Deleted rows are overwritten, not left readable in free pages.
            exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=ON;")
            let version = rows("PRAGMA user_version") { sqlite3_column_int64($0, 0) }.first ?? 0
            let tables = Set(rows("SELECT name FROM sqlite_master WHERE type='table'") { Self.text($0, 0) ?? "" })
            if version < Self.schemaVersion && tables.contains("captures") && !tables.contains("captures_plain") {
                // Version 1 kept titles, addresses and text in the clear (and FTS5 a full copy of them).
                // Its rows wait in captures_plain until they're all sealed (migratePlain), however
                // many launches that takes. Its time index goes with it, so the new table gets its own.
                exec("ALTER TABLE captures RENAME TO captures_plain; DROP INDEX IF EXISTS captures_time; DROP TRIGGER IF EXISTS captures_ai; DROP TRIGGER IF EXISTS captures_ad; DROP TABLE IF EXISTS captures_fts;")
            }
            // What a capture says (title, address, text, labels) is sealed (DataVault) in `sealed`.
            // The full-text index is contentless: it holds each capture's words as an index for
            // search (not its text in order), and snippets are cut from the opened text instead.
            exec("""
            CREATE TABLE IF NOT EXISTS captures(
                id INTEGER PRIMARY KEY, time REAL NOT NULL, bundle TEXT, app TEXT, sealed BLOB,
                vector BLOB, vscale REAL, thumb TEXT, bytes INTEGER DEFAULT 0);
            CREATE INDEX IF NOT EXISTS captures_time ON captures(time);
            CREATE VIRTUAL TABLE IF NOT EXISTS captures_fts USING fts5(
                title, location, text, labels, content='', tokenize='unicode61 remove_diacritics 2');
            PRAGMA user_version = \(Self.schemaVersion);
            """)
            // Version 2 has no triggers. A copy of 1.12 or earlier opening this file adds its own
            // (they copy a `title` column that's gone now, so every capture would fail): taken off.
            exec("DROP TRIGGER IF EXISTS captures_ai; DROP TRIGGER IF EXISTS captures_ad; DROP TRIGGER IF EXISTS captures_au;")
            migrationPending = !rows("SELECT name FROM sqlite_master WHERE type='table' AND name='captures_plain'") { _ in 1 }.isEmpty
            if migrationPending { migratePlain() }
            return true
        }
    }

    /// Not a database, or one whose tables can't be read. (Lock held, just opened.)
    private var isDamaged: Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        var code = sqlite3_prepare_v2(db, "SELECT count(*) FROM sqlite_master", -1, &statement, nil)
        if code == SQLITE_OK { code = sqlite3_step(statement) }
        return [SQLITE_NOTADB, SQLITE_CORRUPT].contains(code & 0xFF)
    }

    static let schemaVersion: Int64 = 2
    /// Version 1's rows are still waiting to be sealed (the data key wasn't there yet). Lock held.
    private var migrationPending = false

    /// The words of a capture, sealed together in one blob.
    private struct Words: Codable {
        var title: String?
        var location: String?
        var text: String
        var labels: String?
    }

    /// Moves version 1's rows into the sealed table, seals their pictures, then drops the plain table
    /// and rewrites the file so nothing readable is left in it (lock held). All or nothing: without
    /// the data key (a Keychain prompt denied or still up), or if any row fails, nothing changes and
    /// it's tried again later, so a capture is never lost on the way. Old rows get new ids, so ones
    /// taken meanwhile never clash with them.
    private func migratePlain() {
        guard DataVault.key != nil else {
            DebugHooks.log("Recall: waiting for the data key to seal older captures")
            return
        }
        let old = rows("SELECT time, bundle, app, title, location, text, labels, vector, vscale, thumb, bytes FROM captures_plain") { stmt -> (Double, String?, String?, Words, Data?, Double, String?, Int64) in
            let vector: Data? = sqlite3_column_blob(stmt, 7).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(stmt, 7))) }
            return (sqlite3_column_double(stmt, 0), Self.text(stmt, 1), Self.text(stmt, 2),
                    Words(title: Self.text(stmt, 3), location: Self.text(stmt, 4), text: Self.text(stmt, 5) ?? "", labels: Self.text(stmt, 6)),
                    vector, sqlite3_column_double(stmt, 8), Self.text(stmt, 9), sqlite3_column_int64(stmt, 10))
        }
        exec("BEGIN")
        var failed = false
        for row in old {
            guard let sealed = try? DataVault.seal(JSONEncoder().encode(row.3)) else { failed = true; break }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO captures(time, bundle, app, sealed, vector, vscale, thumb, bytes) VALUES (?,?,?,?,?,?,?,?)", -1, &stmt, nil) == SQLITE_OK else { failed = true; break }
            sqlite3_bind_double(stmt, 1, row.0)
            bind(stmt, 2, row.1)
            bind(stmt, 3, row.2)
            bindBlob(stmt, 4, sealed)
            if let vector = row.4 { bindBlob(stmt, 5, vector); sqlite3_bind_double(stmt, 6, row.5) }
            bind(stmt, 7, row.6)
            sqlite3_bind_int64(stmt, 8, row.7)
            let done = sqlite3_step(stmt) == SQLITE_DONE
            sqlite3_finalize(stmt)
            guard done else { failed = true; break }
            index(sqlite3_last_insert_rowid(db), row.3)
        }
        if failed {
            exec("ROLLBACK")
            DebugHooks.log("Recall: sealing older captures failed; trying again later")
            return
        }
        guard exec("DROP TABLE captures_plain") else {
            exec("ROLLBACK")
            return
        }
        exec("COMMIT")
        migrationPending = false
        exec("PRAGMA wal_checkpoint(TRUNCATE); VACUUM;")
        let thumbs = old.compactMap(\.6)
        DispatchQueue.global(qos: .utility).async {
            for name in thumbs { DataVault.sealFile(at: Self.frames.appendingPathComponent(name)) }
        }
    }

    /// Adds a capture's words to the full-text index (lock held).
    private func index(_ id: Int64, _ words: Words) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO captures_fts(rowid, title, location, text, labels) VALUES (?,?,?,?,?)", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        bind(stmt, 2, words.title)
        bind(stmt, 3, words.location)
        bind(stmt, 4, words.text)
        bind(stmt, 5, words.labels)
        sqlite3_step(stmt)
    }

    /// Takes a capture out of the index: a contentless index is told the words it's forgetting (lock held).
    private func unindex(_ id: Int64, _ words: Words) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO captures_fts(captures_fts, rowid, title, location, text, labels) VALUES ('delete',?,?,?,?,?)", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        bind(stmt, 2, words.title)
        bind(stmt, 3, words.location)
        bind(stmt, 4, words.text)
        bind(stmt, 5, words.labels)
        sqlite3_step(stmt)
    }

    private static func words(_ stmt: OpaquePointer?, _ column: Int32) -> Words? {
        guard let blob = sqlite3_column_blob(stmt, column) else { return nil }
        let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, column)))
        return (try? DataVault.open(data)).flatMap { try? JSONDecoder().decode(Words.self, from: $0) }
    }

    private func bindBlob(_ stmt: OpaquePointer?, _ index: Int32, _ data: Data) {
        _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32(data.count), Self.SQLITE_TRANSIENT) }
    }

    /// A picture's file as something to show or read: an opened copy (the stored one is sealed).
    static func thumbnailURL(_ name: String) -> URL? {
        DataVault.openedCopy(of: frames.appendingPathComponent(name), named: "recall-" + name.replacingOccurrences(of: "/", with: "-"))
    }

    /// Lets go of the database (Recall was turned off, or everything was forgotten).
    func close() {
        lock.withLock {
            sqlite3_close(db)
            db = nil
        }
    }

    // MARK: - Writing

    func insert(_ c: Capture) {
        guard open(create: true) else { return }
        let words = Words(title: c.title, location: c.location, text: c.text, labels: c.labels.isEmpty ? nil : c.labels.joined(separator: " "))
        // Without the key nothing is kept: Recall never writes what was on screen in the clear.
        guard let sealed = try? DataVault.seal(JSONEncoder().encode(words)) else { return }
        lock.withLock {
            if migrationPending { migratePlain() }
            let sql = "INSERT INTO captures(time, bundle, app, sealed, vector, vscale, thumb, bytes) VALUES (?,?,?,?,?,?,?,?)"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, c.time.timeIntervalSince1970)
            bind(stmt, 2, c.bundleID)
            bind(stmt, 3, c.appName)
            bindBlob(stmt, 4, sealed)
            if let (data, scale) = c.vector.map(Self.quantize) {
                bindBlob(stmt, 5, data)
                sqlite3_bind_double(stmt, 6, Double(scale))
            }
            bind(stmt, 7, c.thumbnail)
            sqlite3_bind_int64(stmt, 8, c.bytes)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                DebugHooks.log("Recall: capture not saved: \(String(cString: sqlite3_errmsg(db)))")
                return
            }
            index(sqlite3_last_insert_rowid(db), words)
        }
    }

    /// Captures still without a vector (MobileCLIP wasn't loaded when they were taken), newest first.
    func needingVectors(limit: Int) -> [(id: Int64, thumb: String)] {
        guard open() else { return [] }
        return lock.withLock {
            rows("SELECT id, thumb FROM captures WHERE vector IS NULL AND thumb IS NOT NULL ORDER BY time DESC LIMIT \(limit)") { stmt in
                (sqlite3_column_int64(stmt, 0), Self.text(stmt, 1) ?? "")
            }
        }
    }
    func setVector(_ id: Int64, _ vector: [Float]) {
        guard open() else { return }
        lock.withLock {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE captures SET vector = ?, vscale = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            let (data, scale) = Self.quantize(vector)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32(data.count), Self.SQLITE_TRANSIENT) }
            sqlite3_bind_double(stmt, 2, Double(scale))
            sqlite3_bind_int64(stmt, 3, id)
            sqlite3_step(stmt)
        }
    }

    /// Forgets captures taken since `date` (the last hour), pictures included.
    func forget(since date: Date) {
        delete(where: "time >= \(date.timeIntervalSince1970)")
    }

    /// Forgets everything: the database and every picture.
    func forgetAll() {
        close()
        try? FileManager.default.removeItem(at: Self.folder)
    }

    /// Drops what's older than `keep`, then the oldest until it all fits the disk budget.
    func prune(keep: TimeInterval) {
        guard open() else { return }
        delete(where: "time < \(Date().addingTimeInterval(-keep).timeIntervalSince1970)")
        var total = usedBytes()
        while total > Self.diskBudget {
            let count = lock.withLock { rows("SELECT COUNT(*) FROM captures") { sqlite3_column_int64($0, 0) }.first ?? 0 }
            guard count > 0 else { break }
            let cutoff = lock.withLock {
                rows("SELECT time FROM captures ORDER BY time LIMIT 1 OFFSET \(max(count / 10, 1))") { sqlite3_column_double($0, 0) }.first
            }
            guard let cutoff else { break }
            delete(where: "time < \(cutoff)")
            total = usedBytes()
        }
        _ = lock.withLock { exec("PRAGMA wal_checkpoint(TRUNCATE); PRAGMA optimize;") }
    }

    private func delete(where condition: String) {
        guard open() else { return }
        let thumbs: [String?] = lock.withLock {
            // The index is contentless: each capture's words are opened to take them back out of it.
            let gone = rows("SELECT id, sealed, thumb FROM captures WHERE \(condition)") { stmt in
                (sqlite3_column_int64(stmt, 0), Self.words(stmt, 1), Self.text(stmt, 2))
            }
            exec("BEGIN")
            for (id, words, _) in gone {
                // Words that can't be opened stay in the index, matching nothing (searches join captures).
                if let words { unindex(id, words) }
            }
            // Always ended, one way or the other: a transaction left open would swallow every
            // capture after it (none of them committed).
            guard exec("DELETE FROM captures WHERE \(condition)") else {
                exec("ROLLBACK")
                return []
            }
            exec("COMMIT")
            return gone.map(\.2)
        }
        for name in thumbs.compactMap({ $0 }) { try? FileManager.default.removeItem(at: Self.frames.appendingPathComponent(name)) }
    }

    // MARK: - Reading

    /// Pictures plus text, and the database file itself.
    func usedBytes() -> Int64 {
        guard open() else { return 0 }
        let rowsBytes = lock.withLock { rows("SELECT COALESCE(SUM(bytes), 0) FROM captures") { sqlite3_column_int64($0, 0) }.first ?? 0 }
        let fm = FileManager.default
        let files = ["recall.sqlite", "recall.sqlite-wal"].reduce(Int64(0)) { sum, name in
            sum + ((try? fm.attributesOfItem(atPath: Self.folder.appendingPathComponent(name).path)[.size] as? Int64) ?? 0)
        }
        return rowsBytes + files
    }

    var count: Int {
        guard open() else { return 0 }
        return lock.withLock { Int(rows("SELECT COUNT(*) FROM captures") { sqlite3_column_int64($0, 0) }.first ?? 0) }
    }

    /// Every app seen, by name, with its bundle ID (to match "in Slack").
    func apps() -> [(name: String, bundleID: String)] {
        guard open() else { return [] }
        return lock.withLock {
            rows("SELECT app, bundle FROM captures WHERE app IS NOT NULL GROUP BY bundle") { (Self.text($0, 0) ?? "", Self.text($0, 1) ?? "") }
        }
    }

    /// Captures in the time range and apps, matching any of `words` (best first by BM25), or the
    /// newest when there are no words.
    func search(words: [String], from: Date?, to: Date?, bundleIDs: [String], limit: Int) -> [Hit] {
        guard open() else { return [] }
        var conditions: [String] = []
        if let from { conditions.append("c.time >= \(from.timeIntervalSince1970)") }
        if let to { conditions.append("c.time < \(to.timeIntervalSince1970)") }
        if !bundleIDs.isEmpty { conditions.append("c.bundle IN (\(bundleIDs.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")))") }
        let columns = "c.id, c.time, c.bundle, c.app, c.sealed, c.vector, c.vscale, c.thumb"
        let match = Self.matchExpression(words)
        let sql: String
        if match != nil {
            let filter = conditions.isEmpty ? "" : " AND " + conditions.joined(separator: " AND ")
            // Title and address weigh most: they say what the window was.
            sql = """
            SELECT \(columns), bm25(captures_fts, 6.0, 4.0, 1.0, 1.5) AS rank
            FROM captures_fts JOIN captures c ON c.id = captures_fts.rowid
            WHERE captures_fts MATCH ?\(filter) ORDER BY rank LIMIT \(limit)
            """
        } else {
            let filter = conditions.isEmpty ? "" : " WHERE " + conditions.joined(separator: " AND ")
            sql = "SELECT \(columns), 0 FROM captures c\(filter) ORDER BY c.time DESC LIMIT \(limit)"
        }
        let terms = words.map { $0.filter { $0.isLetter || $0.isNumber } }.filter { $0.count >= 2 }
        return lock.withLock {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                DebugHooks.log("Recall search failed: \(String(cString: sqlite3_errmsg(db)))")
                return []
            }
            defer { sqlite3_finalize(stmt) }
            if let match { sqlite3_bind_text(stmt, 1, match, -1, Self.SQLITE_TRANSIENT) }
            var hits: [Hit] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                var vector: [Float]?
                if let blob = sqlite3_column_blob(stmt, 5) {
                    let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 5)))
                    vector = Self.floats(data, scale: Float(sqlite3_column_double(stmt, 6)))
                }
                let words = Self.words(stmt, 4)
                hits.append(Hit(id: sqlite3_column_int64(stmt, 0),
                                time: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                                bundleID: Self.text(stmt, 2), appName: Self.text(stmt, 3), title: words?.title,
                                location: words?.location,
                                snippet: Self.snippet(words?.text ?? "", terms: terms),
                                bm25: sqlite3_column_double(stmt, 8), vector: vector,
                                thumb: Self.text(stmt, 7)))
            }
            return hits
        }
    }

    // MARK: - Browsing (Your Data)

    /// One capture as listed for browsing: no text and no picture yet (each is opened when shown).
    struct Entry: Sendable, Identifiable, Hashable {
        let id: Int64
        let time: Date
        let bundleID: String?
        let appName: String?
        let title: String?
        let location: String?
        /// The picture's file name inside `frames` (sealed).
        let thumb: String?
    }

    /// How many captures each day has, newest day first.
    func days() -> [(day: Date, count: Int)] {
        guard open() else { return [] }
        let times = lock.withLock { rows("SELECT time FROM captures ORDER BY time DESC") { sqlite3_column_double($0, 0) } }
        let calendar = Calendar.current
        var out: [(day: Date, count: Int)] = []
        for t in times {
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: t))
            if out.last?.day == day { out[out.count - 1].count += 1 } else { out.append((day, 1)) }
        }
        return out
    }

    /// The captures in a time range, newest first.
    func entries(from: Date, to: Date, limit: Int = 5_000) -> [Entry] {
        guard open() else { return [] }
        let sql = "SELECT id, time, bundle, app, sealed, thumb FROM captures WHERE time >= \(from.timeIntervalSince1970) AND time < \(to.timeIntervalSince1970) ORDER BY time DESC LIMIT \(limit)"
        return lock.withLock {
            rows(sql) { stmt in
                let words = Self.words(stmt, 4)
                return Entry(id: sqlite3_column_int64(stmt, 0), time: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                             bundleID: Self.text(stmt, 2), appName: Self.text(stmt, 3), title: words?.title,
                             location: words?.location, thumb: Self.text(stmt, 5))
            }
        }
    }

    /// A capture's picture, opened in memory only (nothing written to disk in the clear), scaled to
    /// at most `maxPixels` on its longer side. Off the main thread.
    static func picture(_ thumb: String, maxPixels: Int) -> CGImage? {
        guard let data = DataVault.read(frames.appendingPathComponent(thumb)),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Forgets one capture, its picture included.
    func forget(id: Int64) {
        delete(where: "id = \(id)")
    }

    /// The text of one capture, for the model to answer from.
    func text(of id: Int64) -> String {
        guard open() else { return "" }
        return lock.withLock { rows("SELECT sealed FROM captures WHERE id = \(id)") { Self.words($0, 0)?.text ?? "" }.first ?? "" }
    }

    /// About 18 words of the text around the first word searched for (or its start), on one line:
    /// what FTS5's snippet() gave before the index became contentless.
    static func snippet(_ text: String, terms: [String], words count: Int = 18) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return "" }
        let fold: (Substring) -> String = { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let wanted = terms.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let hit = wanted.isEmpty ? nil : words.firstIndex { word in
            let w = fold(word).filter { $0.isLetter || $0.isNumber }
            return wanted.contains { w.hasPrefix($0) }
        }
        guard let hit else {
            let start = words.prefix(count).joined(separator: " ")
            return String(start.prefix(160)) + (words.count > count ? "…" : "")
        }
        let from = max(0, hit - count / 3), to = min(words.count, from + count)
        return (from > 0 ? "…" : "") + words[from..<to].joined(separator: " ") + (to < words.count ? "…" : "")
    }

    /// FTS5 query: each word as a prefix, any of them (BM25 ranks captures with more of them higher).
    static func matchExpression(_ words: [String]) -> String? {
        let terms = words.map { $0.filter { $0.isLetter || $0.isNumber } }.filter { $0.count >= 2 }
        guard !terms.isEmpty else { return nil }
        return terms.map { "\"\($0)\"*" }.joined(separator: " OR ")
    }

    // MARK: - SQLite

    /// Called with the lock held.
    @discardableResult
    private func exec(_ sql: String) -> Bool {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
            DebugHooks.log("Recall SQL: \(error.map { String(cString: $0) } ?? "error")")
            sqlite3_free(error)
            return false
        }
        return true
    }

    /// Called with the lock held.
    private func rows<T>(_ sql: String, _ read: (OpaquePointer?) -> T) -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(read(stmt)) }
        return out
    }

    private func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(stmt, index, value, -1, Self.SQLITE_TRANSIENT) } else { sqlite3_bind_null(stmt, index) }
    }

    private static func text(_ stmt: OpaquePointer?, _ column: Int32) -> String? {
        sqlite3_column_text(stmt, column).map { String(cString: $0) }
    }

    /// 512 values as bytes with their scale, as the picture index keeps them.
    private static func quantize(_ values: [Float]) -> (Data, Float) {
        let scale = max(values.map(abs).max() ?? 0, .leastNormalMagnitude) / 127
        return (Data(values.map { UInt8(bitPattern: Int8(($0 / scale).rounded())) }), scale)
    }

    private static func floats(_ data: Data, scale: Float) -> [Float]? {
        let values = data.map { Float(Int8(bitPattern: $0)) * scale }
        let norm = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? values.map { $0 / norm } : nil
    }
}
