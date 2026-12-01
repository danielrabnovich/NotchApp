import CryptoKit
import Foundation
import Security

/// Encryption at rest for what NotchApp keeps that's private: clipboard history, chats, call
/// transcripts and Recall. Files are sealed with AES-GCM under one key kept in the login
/// Keychain, which macOS hands only to NotchApp (another app asking gets a password prompt).
/// A file stolen off the disk, or read by another program, is noise without it.
///
/// Files written before this existed are read as they are and sealed the next time they're saved.
enum DataVault {
    static let keychainService = "com.notchapp.NotchApp.vault"
    private static let account = "data-key"
    /// Marks a sealed file: "NVLT", a format version, then AES-GCM's nonce + ciphertext + tag.
    private static let magic = Data("NVLT\u{1}".utf8)

    enum Failure: Error { case noKey, unreadable }

    // MARK: - Key

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cached: SymmetricKey?
    nonisolated(unsafe) private static var resolved = false
    /// The Keychain said no (denied, locked, cancelled): not asked again until the next launch, so a
    /// denied prompt doesn't come back with every capture or save.
    nonisolated(unsafe) private static var refused = false
    nonisolated(unsafe) private static var waiters: [@MainActor () -> Void] = []
    /// Keychain lookups happen one at a time, here, never on the main thread: the first one after
    /// an update signed differently (or a reset Keychain) can put up a password prompt, and the app
    /// must keep working while it's on screen.
    private static let fetchQueue = DispatchQueue(label: "NotchApp.DataVault.key", qos: .userInitiated)

    /// Only the real app keeps its key in the Keychain. Tests (and anything else hosting this code)
    /// get a throwaway key, so they never create or touch the app's item.
    private static let usesKeychain = Bundle.main.bundleIdentifier?.hasPrefix("com.notchapp.NotchApp") == true

    /// The key, or nil while it isn't available. On the main thread this never waits or prompts:
    /// it's the key once `prepare()` has fetched it. Elsewhere it fetches (or makes) it first.
    static var key: SymmetricKey? {
        let (key, no) = cacheLock.withLock { (cached, refused) }
        if let key { return key }
        if no || Thread.isMainThread { return nil }
        return fetchQueue.sync { fetch() }
    }

    /// At launch: fetches (or makes) the key in the background, then runs what waited for it.
    static func prepare() {
        fetchQueue.async {
            _ = fetch()
            let ready = cacheLock.withLock { () -> [@MainActor () -> Void] in
                resolved = true
                defer { waiters = [] }
                return waiters
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { ready.forEach { $0() } } }
        }
    }

    /// Runs `block` on the main thread once the key has been looked for (at once if it has). Stores
    /// that read sealed files at launch load from here, so a Keychain prompt never blocks the app.
    /// Without a key (the prompt was denied) the block still runs: reads come back empty and writes
    /// do nothing, so sealed files are left as they are for next time.
    static func whenReady(_ block: @escaping @MainActor () -> Void) {
        let now = cacheLock.withLock { () -> Bool in
            if resolved { return true }
            waiters.append(block)
            return false
        }
        if now {
            if Thread.isMainThread { MainActor.assumeIsolated { block() } } else { DispatchQueue.main.async { MainActor.assumeIsolated { block() } } }
        }
    }

    /// On `fetchQueue` only.
    private static func fetch() -> SymmetricKey? {
        let (known, no) = cacheLock.withLock { (cached, refused) }
        if let known { return known }
        if no { return nil }
        guard usesKeychain else {
            let key = SymmetricKey(size: .bits256)
            cacheLock.withLock { cached = key }
            return key
        }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 {
            let key = SymmetricKey(data: data)
            cacheLock.withLock { cached = key }
            return key
        }
        // Denied, locked or cancelled: nothing now; the next launch asks again.
        guard status == errSecItemNotFound else {
            DebugHooks.log("DataVault: Keychain said \(status)")
            cacheLock.withLock { refused = true }
            return nil
        }
        let fresh = SymmetricKey(size: .bits256)
        let raw = fresh.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
                                  kSecAttrAccount as String: account, kSecValueData as String: raw,
                                  kSecAttrLabel as String: "NotchApp data key",
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
            cacheLock.withLock { refused = true }
            return nil
        }
        cacheLock.withLock { cached = fresh }
        return fresh
    }

    // MARK: - Sealing

    static func isSealed(_ data: Data) -> Bool { data.starts(with: magic) }

    static func seal(_ plain: Data) throws -> Data {
        guard let key else { throw Failure.noKey }
        return try seal(plain, key: key)
    }

    static func seal(_ plain: Data, key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plain, using: key).combined else { throw Failure.unreadable }
        return magic + combined
    }

    /// Sealed data opened; anything else (a file from before encryption) returned as it is.
    static func open(_ data: Data) throws -> Data {
        guard isSealed(data) else { return data }
        guard let key else { throw Failure.noKey }
        return try open(data, key: key)
    }

    static func open(_ data: Data, key: SymmetricKey) throws -> Data {
        guard isSealed(data) else { return data }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(magic.count)), using: key)
        } catch {
            throw Failure.unreadable
        }
    }

    // MARK: - Files

    /// Reads and opens a file; nil when it isn't there or can't be opened. A sealed file the key
    /// doesn't open (the Keychain item was deleted) is set aside, never overwritten silently.
    static func read(_ url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try open(data)
        } catch Failure.unreadable {
            // Only the app itself, with its real key, sets a file aside (a test's throwaway key
            // would otherwise move the person's files).
            if usesKeychain { try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("unreadable")) }
            return nil
        } catch {
            return nil
        }
    }

    /// Seals and writes atomically, readable only by this user. Without a key nothing is written.
    @discardableResult
    static func write(_ plain: Data, to url: URL) -> Bool {
        // Outside the real app (tests) the key is a throwaway one: a file sealed with it is lost for
        // good once the process ends. That happened to a real call on 2026-11-28, when a test run
        // loaded the meetings and sealed them. So there, only temporary files are ever written.
        guard usesKeychain || isTemporary(url) else {
            DebugHooks.log("DataVault: refused to seal \(url.lastPathComponent) outside the app")
            return false
        }
        guard let sealed = try? seal(plain) else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        guard (try? sealed.write(to: url, options: [.atomic])) != nil else { return false }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }

    /// Inside the temporary folder (where tests keep their files).
    static func isTemporary(_ url: URL) -> Bool {
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        return folder == temp || folder.hasPrefix(temp.hasSuffix("/") ? temp : temp + "/")
    }

    /// Seals a file that was written in the clear (a recorder's output), in place.
    @discardableResult
    static func sealFile(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        if isSealed(data) { return true }
        return write(data, to: url)
    }

    // MARK: - Opened copies

    /// A private folder for opened copies of sealed files that other code needs as a file (drag
    /// and drop, Quick Look, audio playback). Emptied at launch and at quit.
    static let openedFolder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NotchAppOpened", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }()

    /// An opened copy of a sealed file under the name given, made once and reused. Plain files come
    /// back as they are.
    static func openedCopy(of url: URL, named name: String? = nil) -> URL? {
        let target = openedFolder.appendingPathComponent(name ?? url.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard isSealed(data) else { return url }
        guard let plain = try? open(data) else { return nil }
        try? FileManager.default.createDirectory(at: openedFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? plain.write(to: target, options: .atomic)) != nil else { return nil }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        return target
    }

    static func removeOpenedCopies() {
        try? FileManager.default.removeItem(at: openedFolder)
        try? FileManager.default.createDirectory(at: openedFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
