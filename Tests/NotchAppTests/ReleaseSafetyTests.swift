import CryptoKit
import Foundation
import Testing
@testable import NotchApp

/// The updater's version rule, the remote kill switch's ranges and the data vault's sealing.
@MainActor
struct ReleaseSafetyTests {
    @Test func updaterOffersOnlyNewerVersions() {
        #expect(AppUpdater.isNewer("1.13.0", than: "1.12.1"))
        #expect(AppUpdater.isNewer("1.10.0", than: "1.9.0"))
        #expect(AppUpdater.isNewer("1.13.0", than: "1.13.0-beta.3"))
        #expect(!AppUpdater.isNewer("1.13.0-beta.3", than: "1.13.0"))
        #expect(!AppUpdater.isNewer("1.12.1", than: "1.12.1"))
        #expect(!AppUpdater.isNewer("not-a-version", than: "1.0.0"))
        // A copy with an unreadable version takes any real release.
        #expect(AppUpdater.isNewer("1.0.0", than: "?"))
    }

    @Test func trustedTeamsAlwaysIncludeTheRunningOne() {
        #expect(AppUpdater.trustedTeams("ABCDE12345").contains("ABCDE12345"))
    }

    @Test func remoteSwitchRanges() {
        #expect(RemoteSwitches.matches("27.2.0", ">=27.2"))
        #expect(RemoteSwitches.matches("27.3", ">=27.2"))
        #expect(!RemoteSwitches.matches("27.1.4", ">=27.2"))
        #expect(RemoteSwitches.matches("1.13.0", "<=1.13.0"))
        #expect(!RemoteSwitches.matches("1.13.1", "<=1.13.0"))
        #expect(RemoteSwitches.matches("1.13.0", "<1.14"))
        #expect(RemoteSwitches.matches("1.13.0", ">1.12.9"))
        #expect(RemoteSwitches.matches("1.13.0", "=1.13"))
        #expect(RemoteSwitches.matches("1.13.0", "1.13.0"))
        #expect(RemoteSwitches.matches("1.13.0", nil))
        #expect(RemoteSwitches.matches("1.13.0", " "))
        // A range that can't be read matches nothing, so a typo never switches everyone off.
        #expect(!RemoteSwitches.matches("1.13.0", ">=soon"))
    }

    @Test func vaultRoundTripsAndRejectsTampering() throws {
        let key = SymmetricKey(size: .bits256)
        let plain = Data("clipboard: hunter2".utf8)
        let sealed = try DataVault.seal(plain, key: key)
        #expect(DataVault.isSealed(sealed))
        #expect(!sealed.contains(plain))
        #expect(try DataVault.open(sealed, key: key) == plain)
        // Each seal uses a fresh nonce.
        #expect(try DataVault.seal(plain, key: key) != sealed)

        var tampered = sealed
        tampered[tampered.count - 1] ^= 0xFF
        #expect(throws: DataVault.Failure.self) { try DataVault.open(tampered, key: key) }
        #expect(throws: DataVault.Failure.self) { try DataVault.open(sealed, key: SymmetricKey(size: .bits256)) }
    }

    @Test func vaultReadsFilesFromBeforeEncryption() throws {
        let legacy = Data("[{\"text\":\"old\"}]".utf8)
        #expect(!DataVault.isSealed(legacy))
        #expect(try DataVault.open(legacy, key: SymmetricKey(size: .bits256)) == legacy)
    }

    /// Tests seal with a throwaway key: they must never create, change or delete the app's Keychain
    /// item (or prompt for it). The real app may well have made one on this Mac already; what
    /// matters is that a test run leaves it exactly as it was. (A test run once made it, and a
    /// clean-up then deleted it along with the only key to a sealed call.)
    @Test func vaultNeverTouchesTheKeychainOutsideTheApp() async throws {
        let before = keychainItemStamp()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vault-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let ok = await Task.detached { DataVault.write(Data("secret".utf8), to: file) }.value
        #expect(ok)
        let back = await Task.detached { DataVault.read(file) }.value
        #expect(back == Data("secret".utf8))
        #expect(keychainItemStamp() == before)
    }

    /// Outside the app, files that aren't temporary are never sealed: a throwaway key would lock
    /// them for good once the test ends (how a real call was lost on 2026-11-28).
    @Test func vaultNeverSealsRealFilesOutsideTheApp() async throws {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("NotchAppTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!DataVault.isTemporary(folder.appendingPathComponent("x")))

        let fresh = folder.appendingPathComponent("new.json")
        let wrote = await Task.detached { DataVault.write(Data("{}".utf8), to: fresh) }.value
        #expect(!wrote)
        #expect(!FileManager.default.fileExists(atPath: fresh.path))

        let plain = folder.appendingPathComponent("old.json")
        try Data("in the clear".utf8).write(to: plain)
        let sealed = await Task.detached { DataVault.sealFile(at: plain) }.value
        #expect(!sealed)
        #expect(try Data(contentsOf: plain) == Data("in the clear".utf8))
    }

    /// When the app's item was made and last changed, or nil when there isn't one. Attributes only:
    /// reading them never asks for the key, so this can't put up a prompt.
    private func keychainItemStamp() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: DataVault.keychainService,
                                    kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let items = out as? [[String: Any]] else { return nil }
        return items.map { "\($0[kSecAttrCreationDate as String] ?? "-")|\($0[kSecAttrModificationDate as String] ?? "-")" }
            .sorted().joined(separator: ",")
    }
}
