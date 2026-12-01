import AppKit
import ServiceManagement

/// Settings → About → Uninstall NotchApp: puts back everything NotchApp changed outside its own
/// folders, optionally erases what it keeps, moves the app to the Trash and quits.
///
/// Changes outside NotchApp's folders, each undone here:
/// - the read-only Claude Code hooks in ~/.claude/settings.json (Settings → Agents)
/// - the `notch` command's link on the PATH (Settings → Agents)
/// - NotchApp's MCP server in Claude Code, when `claude` is installed
/// - the sudoers rule that lets Keep Awake run with the lid closed (asks for the password)
/// - lid sleep, if Keep Awake had it off; Caps Lock, if it was a Hyper key
/// - the login item
@MainActor
enum SelfUninstaller {
    /// What NotchApp keeps (asked about separately: tasks and notes live here).
    static var dataLocations: [URL] {
        let fm = FileManager.default
        let library = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let id = Bundle.main.bundleIdentifier ?? "com.notchapp.NotchApp"
        return [
            library.appendingPathComponent("Application Support/NotchApp"),
            library.appendingPathComponent("Caches/\(id)"),
            library.appendingPathComponent("Logs/NotchApp"),
            library.appendingPathComponent("HTTPStorages/\(id)"),
            library.appendingPathComponent("WebKit/\(id)"),
            library.appendingPathComponent("Saved Application State/\(id).savedState"),
        ]
    }

    static func confirm() {
        let alert = NSAlert()
        alert.messageText = "Uninstall NotchApp?"
        alert.informativeText = "NotchApp puts back what it changed on this Mac (its Claude Code hooks, the notch command, "
            + "the Keep Awake lid rule, Caps Lock and the login item), moves itself to the Trash and quits."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Uninstall").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Also erase my NotchApp data: tasks, notes, clipboard history, chats, transcripts, Recall and saved keys"
        alert.suppressionButton?.state = .off
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let erase = alert.suppressionButton?.state == .on
        Task { await run(eraseData: erase) }
    }

    static func run(eraseData: Bool) async {
        var problems: [String] = []

        // Claude Code: hooks, then the MCP server (only if it's ours).
        AgentHooks.shared.refreshInstalled()
        if AgentHooks.shared.installed {
            do { try AgentHooks.shared.setInstalled(false) } catch { problems.append("Claude Code hooks: \(error.localizedDescription)") }
        }
        if let claude = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude").path]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let listed = await Shell.run(claude, ["mcp", "get", "notchapp"], timeout: 20)
            if listed.ok, listed.out.contains("/NotchApp.app/") {
                _ = await Shell.run(claude, ["mcp", "remove", "notchapp", "--scope", "user"], timeout: 20)
            }
        }

        // The `notch` link: only links that point into a NotchApp copy.
        for folder in CommandBridge.linkFolders {
            let link = folder.appendingPathComponent("notch")
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path),
               target.hasSuffix(".app/Contents/MacOS/notch") {
                do { try FileManager.default.removeItem(at: link) } catch { problems.append("\(link.path): \(error.localizedDescription)") }
            }
        }

        // Sleep, Caps Lock and the lid rule.
        KeepAwake.shared.stop(announce: false)
        LidSleep.restoreNow()
        HyperKey.shared.stop()
        if FileManager.default.fileExists(atPath: LidSleep.rulePath) {
            let removed = await Shell.runAsAdmin("/bin/rm -f \(LidSleep.rulePath)",
                                                 prompt: "NotchApp is removing the rule that let Keep Awake run with the lid closed.")
            if !removed { problems.append("\(LidSleep.rulePath) is still there (remove it with: sudo rm \(LidSleep.rulePath))") }
        }

        try? await SMAppService.mainApp.unregister()

        if eraseData { erase() }

        guard problems.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "NotchApp couldn't put everything back"
            alert.informativeText = problems.joined(separator: "\n") + "\n\nNotchApp stays installed, so you can try again."
            alert.runModal()
            return
        }

        // Last: the app itself. It keeps running from memory until it quits.
        var trashed: NSURL?
        try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: &trashed)
        NSApp.terminate(nil)
    }

    /// NotchApp's own folders, its preferences and the keys it saved in the Keychain.
    private static func erase() {
        let fm = FileManager.default
        for url in dataLocations { try? fm.removeItem(at: url) }
        for service in ["com.notchapp.NotchApp", "com.notchapp.NotchApp.ai", "com.notchapp.NotchApp.dev", DataVault.keychainService] {
            // One item per call on some keychains: repeat until none is left.
            let query = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary
            for _ in 0..<64 where SecItemDelete(query) == errSecSuccess {}
        }
        if let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
            UserDefaults.standard.synchronize()
            // The cached copy cfprefsd holds would otherwise be written back.
            _ = Shell.runSync("/usr/bin/defaults", ["delete", id], timeout: 10)
        }
    }
}
