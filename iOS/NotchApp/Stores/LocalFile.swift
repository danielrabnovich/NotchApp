import Foundation

/// Files in Application Support/NotchApp, protected by the phone's passcode (readable once it's
/// been unlocked after a restart, so sync can still save while it's locked in a pocket).
enum LocalFile {
    static let folder: URL = {
        let dir = URL.applicationSupportDirectory.appending(path: "NotchApp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func url(_ name: String) -> URL { folder.appending(path: name) }

    static func read(_ name: String) -> Data? { try? Data(contentsOf: url(name)) }

    static func write(_ data: Data, _ name: String) {
        do {
            try data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            print("NotchApp: couldn't save \(name): \(error.localizedDescription)")
        }
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        read(name).flatMap { try? decoder.decode(T.self, from: $0) }
    }

    static func save(_ value: some Encodable, to name: String) {
        if let data = try? encoder.encode(value) { write(data, name) }
    }

    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()
}
