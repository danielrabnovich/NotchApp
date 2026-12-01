import AppKit

/// Where this copy of NotchApp runs from. A download opened straight from ~/Downloads runs from a
/// read-only, randomised copy (App Translocation), and one opened from its disk image can't be
/// written either: neither can update itself. At launch such a copy offers to move itself into
/// Applications and start again from there.
@MainActor
enum AppLocation {
    private static let suppressKey = "moveToApplicationsSuppressed"

    /// Running from a translocated copy (a quarantined download opened where it landed).
    static var isTranslocated: Bool {
        if let original = translocationOriginal(of: Bundle.main.bundleURL), original != Bundle.main.bundleURL { return true }
        return Bundle.main.bundlePath.contains("/AppTranslocation/")
    }

    /// The copy can't replace itself where it is.
    static var isReadOnly: Bool {
        isTranslocated || !FileManager.default.isWritableFile(atPath: Bundle.main.bundleURL.deletingLastPathComponent().path)
            || Bundle.main.bundlePath.hasPrefix("/Volumes/")
    }

    static var isInApplications: Bool {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
    }

    /// At launch: translocated, on a disk image or in Downloads, and not already declined.
    static func offerMoveIfNeeded() {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".demo") != true, !UserDefaults.standard.bool(forKey: suppressKey), !isInApplications else { return }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? "~/Downloads"
        guard isTranslocated || Bundle.main.bundlePath.hasPrefix("/Volumes/") || Bundle.main.bundlePath.hasPrefix(downloads + "/") else { return }
        offerMove(force: false)
    }

    /// Asks, then copies the app into /Applications (replacing an older copy there), and relaunches.
    static func offerMove(force: Bool) {
        let alert = NSAlert()
        alert.messageText = "Move NotchApp to your Applications folder?"
        alert.informativeText = "NotchApp is running from \(isTranslocated ? "a temporary copy of your download" : "outside Applications"). "
            + "In Applications it can keep itself up to date and keep the permissions you give it."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: force ? "Cancel" : "Not Now")
        if !force {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don't ask again"
        }
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: suppressKey) }
        guard answer == .alertFirstButtonReturn else { return }
        do {
            try move()
        } catch {
            let failed = NSAlert()
            failed.messageText = "NotchApp couldn't be moved"
            failed.informativeText = "\(error.localizedDescription)\n\nDrag NotchApp into your Applications folder in Finder, then open it from there."
            failed.runModal()
        }
    }

    private static func move() throws {
        let fm = FileManager.default
        // The real download, not its translocated stand-in.
        let source = translocationOriginal(of: Bundle.main.bundleURL) ?? Bundle.main.bundleURL
        let destination = URL(fileURLWithPath: "/Applications").appendingPathComponent(source.lastPathComponent)
        if fm.fileExists(atPath: destination.path) {
            // An older copy goes to the Trash, so it can be got back.
            try fm.trashItem(at: destination, resultingItemURL: nil)
        }
        try fm.copyItem(at: source, to: destination)
        // The user already opened this download once (Gatekeeper checked it then); without the
        // quarantine flag the copy in Applications isn't translocated again.
        _ = Shell.runSync("/usr/bin/xattr", ["-d", "-r", "com.apple.quarantine", destination.path], timeout: 30)
        // The download itself is left where it was only if it's on a disk image (read-only).
        if !source.path.hasPrefix("/Volumes/") { try? fm.trashItem(at: source, resultingItemURL: nil) }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; /usr/bin/open "$2""#,
                              "sh", String(getpid()), destination.path]
        try relaunch.run()
        NSApp.terminate(nil)
    }

    /// Security's translocation lookup (public since macOS 10.12, but not in the Swift overlay).
    private static func translocationOriginal(of url: URL) -> URL? {
        typealias IsTranslocated = @convention(c) (CFURL, UnsafeMutablePointer<Bool>, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Bool
        typealias OriginalPath = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let isSym = dlsym(handle, "SecTranslocateIsTranslocatedURL"),
              let origSym = dlsym(handle, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        var translocated = false
        guard unsafeBitCast(isSym, to: IsTranslocated.self)(url as CFURL, &translocated, nil), translocated,
              let original = unsafeBitCast(origSym, to: OriginalPath.self)(url as CFURL, nil)?.takeRetainedValue() else { return nil }
        return original as URL
    }
}
