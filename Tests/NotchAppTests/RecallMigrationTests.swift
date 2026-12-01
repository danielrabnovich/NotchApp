import Foundation
import SQLite3
import Testing
@testable import NotchApp

/// Version 1 of Recall's database kept captures in the clear; opening it now seals every row.
struct RecallMigrationTests {
    @Test func versionOneCapturesAreSealedAndKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recall-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("recall.sqlite")

        // A version 1 database, as 1.12 left it.
        var db: OpaquePointer?
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
        let v1 = """
        CREATE TABLE captures(id INTEGER PRIMARY KEY, time REAL NOT NULL, bundle TEXT, app TEXT, title TEXT, location TEXT,
            text TEXT, labels TEXT, vector BLOB, vscale REAL, thumb TEXT, bytes INTEGER DEFAULT 0);
        CREATE INDEX captures_time ON captures(time);
        CREATE VIRTUAL TABLE captures_fts USING fts5(title, location, text, labels, content='captures', content_rowid='id');
        INSERT INTO captures(time, bundle, app, title, location, text) VALUES
            (\(Date().timeIntervalSince1970 - 60), 'com.apple.Terminal', 'Terminal', 'build log', NULL, 'error: zebra crossing failed'),
            (\(Date().timeIntervalSince1970 - 30), 'com.apple.Safari', 'Safari', 'Pricing', 'https://example.com', 'plans and pricing');
        PRAGMA user_version = 1;
        """
        #expect(sqlite3_exec(db, v1, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)

        let store = RecallStore(file: file)
        #expect(store.open())
        let hits = store.search(words: ["zebra"], from: nil, to: nil, bundleIDs: [], limit: 10)
        #expect(hits.count == 1)
        #expect(hits.first?.title == "build log")
        #expect(store.count == 2)
        store.close()

        // Nothing readable is left: no plain table, and the words aren't in the file in the clear.
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE name IN ('captures_plain', 'captures_time')", -1, &stmt, nil)
        var names: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW { names.append(String(cString: sqlite3_column_text(stmt, 0))) }
        sqlite3_finalize(stmt)
        sqlite3_close(db)
        #expect(names == ["captures_time"])
        let raw = try Data(contentsOf: file)
        #expect(raw.range(of: Data("plans and pricing".utf8)) == nil)
    }

    /// 1.12 opening a version 2 file adds its triggers, which copy a column that's gone: every
    /// capture then failed, and a failed prune left a transaction open that swallowed the rest.
    @Test func olderCopysTriggersAreTakenOff() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recall-triggers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("recall.sqlite")

        let first = RecallStore(file: file)
        #expect(first.open(create: true))
        first.close()

        var db: OpaquePointer?
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
        let old = """
        CREATE TRIGGER IF NOT EXISTS captures_ai AFTER INSERT ON captures BEGIN
            INSERT INTO captures_fts(rowid, title, location, text, labels) VALUES (new.id, new.title, new.location, new.text, new.labels);
        END;
        CREATE TRIGGER IF NOT EXISTS captures_ad AFTER DELETE ON captures BEGIN
            INSERT INTO captures_fts(captures_fts, rowid, title, location, text, labels) VALUES ('delete', old.id, old.title, old.location, old.text, old.labels);
        END;
        """
        #expect(sqlite3_exec(db, old, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)

        let store = RecallStore(file: file)
        store.insert(.init(time: Date().addingTimeInterval(-90_000), appName: "Old", text: "yesterday's words"))
        store.prune(keep: 86_400)
        store.insert(.init(appName: "Notes", text: "a capture after the prune"))
        store.close()

        let reopened = RecallStore(file: file)
        #expect(reopened.count == 1)
        #expect(reopened.search(words: ["prune"], from: nil, to: nil, bundleIDs: [], limit: 5).count == 1)
        reopened.close()
    }
}
