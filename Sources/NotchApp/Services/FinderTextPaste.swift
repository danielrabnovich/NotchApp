import AppKit
import Combine

/// ⌘V of plain text in a Finder window saves a .txt file there instead of Finder's binary
/// .textClipping. A key tap catches the paste (needs Accessibility); Finder's own answer for the
/// folder it would paste into (needs Automation of Finder, which NotchApp already asks for).
/// Typing in Finder (renaming, the search field) and copied files paste as usual.
@MainActor
final class FinderTextPaste {
    static let shared = FinderTextPaste()

    private var tap: (port: CFMachPort, source: CFRunLoopSource)?
    private var retryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    func start() {
        AppSettings.shared.$finderPasteAsText
            .sink { [weak self] on in DispatchQueue.main.async { self?.apply(on) } }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                FinderPasteState.finderPID = app?.bundleIdentifier == "com.apple.finder" ? app!.processIdentifier : 0
            }
            .store(in: &cancellables)
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == "com.apple.finder" {
            FinderPasteState.finderPID = front.processIdentifier
        }
    }

    private func apply(_ on: Bool) {
        on ? install() : uninstall()
    }

    private func install() {
        guard tap == nil else { return }
        guard AXIsProcessTrusted() else {
            // Ask once, then pick it up as soon as it's granted.
            if retryTimer == nil { Permissions.shared.request(.accessibility) }
            retryTimer?.invalidate()
            let t = Timer(timeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let me = FinderTextPaste.shared
                    guard AXIsProcessTrusted(), AppSettings.shared.finderPasteAsText else { return }
                    me.retryTimer?.invalidate()
                    me.retryTimer = nil
                    me.install()
                }
            }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            retryTimer = t
            return
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: finderPasteCallback, userInfo: nil),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        CFRunLoopAddSource(TapThread.runLoop, source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = (port, source)
        FinderPasteState.port = port
    }

    private func uninstall() {
        retryTimer?.invalidate()
        retryTimer = nil
        FinderPasteState.port = nil
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap.port, enable: false)
        CFRunLoopRemoveSource(TapThread.runLoop, tap.source, .commonModes)
        CFMachPortInvalidate(tap.port)
        self.tap = nil
    }

    /// The caught paste: write the text into Finder's folder, or hand ⌘V back to Finder.
    fileprivate func paste(_ text: String) {
        guard let folder = Self.finderFolder() else { return Self.repostPaste() }
        let url = Self.freeURL(in: folder, base: Self.fileName(for: text))
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return Self.repostPaste()
        }
        Self.select(url)
    }

    /// Where Finder would paste: the front window's folder, or the Desktop with no window open.
    private static func finderFolder() -> URL? {
        let script = NSAppleScript(source: "tell application \"Finder\" to return POSIX path of (insertion location as alias)")
        var error: NSDictionary?
        guard let path = script?.executeAndReturnError(&error).stringValue else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
              FileManager.default.isWritableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Named like Finder names a clipping: after the start of the text.
    private static func fileName(for text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var name = String(line.prefix(40))
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? "Pasted Text" : name
    }

    private static func freeURL(in folder: URL, base: String) -> URL {
        var url = folder.appendingPathComponent(base + ".txt")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).txt")
            n += 1
        }
        return url
    }

    private static func select(_ url: URL) {
        let path = url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"Finder\" to select (POSIX file \"\(path)\" as alias)")?
            .executeAndReturnError(&error)
    }

    /// Finder gets its ⌘V after all (no folder, no permission): marked so the tap lets it by.
    private static func repostPaste() {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: FinderPasteState.vKey, keyDown: down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: FinderPasteState.marker)
            e.post(tap: .cgSessionEventTap)
        }
    }
}

/// Read on the tap thread, written from the main thread.
enum FinderPasteState {
    nonisolated(unsafe) static var finderPID: pid_t = 0
    nonisolated(unsafe) static var port: CFMachPort?
    static let vKey: CGKeyCode = 9 // kVK_ANSI_V
    static let marker: Int64 = 0x4E_54_58_54 // "NTXT"

    /// Plain text on the clipboard and no files: what Finder would turn into a .textClipping.
    static func clipboardText() -> String? {
        let pb = NSPasteboard.general
        guard let types = pb.types, types.contains(.string), !types.contains(.fileURL) else { return nil }
        guard let text = pb.string(forType: .string), !text.isEmpty else { return nil }
        return text
    }

    /// Finder is typing somewhere (renaming, search, Go to Folder): ⌘V belongs there.
    static func finderIsEditingText(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return false }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element as! AXUIElement, kAXRoleAttribute as CFString, &role)
        let textRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"]
        return (role as? String).map(textRoles.contains) ?? false
    }
}

private func finderPasteCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let port = FinderPasteState.port { CGEvent.tapEnable(tap: port, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    let pid = FinderPasteState.finderPID
    guard type == .keyDown, pid != 0,
          event.getIntegerValueField(.keyboardEventKeycode) == Int64(FinderPasteState.vKey),
          event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
          event.getIntegerValueField(.eventSourceUserData) != FinderPasteState.marker
    else { return Unmanaged.passUnretained(event) }
    let mods = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
    guard mods == .maskCommand,
          let text = FinderPasteState.clipboardText(),
          !FinderPasteState.finderIsEditingText(pid)
    else { return Unmanaged.passUnretained(event) }
    DispatchQueue.main.async { MainActor.assumeIsolated { FinderTextPaste.shared.paste(text) } }
    return nil
}
