import CloudKit
import CryptoKit
import Foundation

/// What sync remembers between launches: the engine's own state (where it got to, what's still to
/// send) and each record's system fields. Holds no user content, only names and change tags, but
/// the app still decides where it's kept (the Mac seals it like the rest of its data).
struct SyncLedger: Codable, Equatable {
    var engineState: CKSyncEngine.State.Serialization?
    /// Record name → archived system fields.
    var systemFields: [String: Data] = [:]
    /// When it last finished a sync, for Settings to show.
    var lastSync: Date?
    /// Where our own reading of the zone got to (archived CKServerChangeToken): see `CloudSync.pull`.
    var pullToken: Data?
    /// The note as this device and iCloud last agreed on it. Optional: earlier versions didn't keep it.
    var agreedNote: AgreedNote?

    /// Enough to tell whether either side has changed since. A fingerprint, not a second copy of the note.
    struct AgreedNote: Codable, Equatable {
        var fingerprint: String
        /// When iCloud saved it, by its own clock: a copy older than this one is out of date.
        var saved: Date?

        init(_ note: SyncNote, saved: Date? = nil) {
            fingerprint = Self.fingerprint(note.text)
            self.saved = saved
        }

        func matches(_ note: SyncNote) -> Bool { Self.fingerprint(note.text) == fingerprint }

        private static func fingerprint(_ text: String) -> String {
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    static func == (a: SyncLedger, b: SyncLedger) -> Bool {
        a.systemFields == b.systemFields && a.lastSync == b.lastSync && (a.engineState == nil) == (b.engineState == nil)
    }
}

/// Where the ledger is kept: two closures, so each app can seal it its own way.
public struct SyncPersistence: Sendable {
    public var load: @Sendable () -> Data?
    public var save: @Sendable (Data) -> Void

    public init(load: @escaping @Sendable () -> Data?, save: @escaping @Sendable (Data) -> Void) {
        self.load = load
        self.save = save
    }

    /// A plain file. On iPhone it's protected until the phone is first unlocked after a restart:
    /// CloudKit's pushes wake the app while locked, and sync must still read it then.
    public static func file(_ url: URL) -> SyncPersistence {
        SyncPersistence(load: { try? Data(contentsOf: url) }, save: { data in
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #if os(iOS)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? data.write(to: url, options: .atomic)
            #endif
        })
    }

    /// Kept in memory only (tests).
    public static func memory() -> SyncPersistence {
        let box = Box()
        return SyncPersistence(load: { box.data }, save: { box.data = $0 })
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Data?
        var data: Data? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }
}

extension SyncLedger {
    static func load(from persistence: SyncPersistence) -> SyncLedger {
        persistence.load().flatMap { try? JSONDecoder().decode(SyncLedger.self, from: $0) } ?? SyncLedger()
    }

    func save(to persistence: SyncPersistence) {
        if let data = try? JSONEncoder().encode(self) { persistence.save(data) }
    }
}
