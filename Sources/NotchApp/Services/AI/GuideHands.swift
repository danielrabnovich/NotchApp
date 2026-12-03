import AppKit
import ApplicationServices

/// What Guide does with its hands: presses a control, clicks a spot, types, presses keys, scrolls,
/// opens a page or an app. Used when Guide clicks for you (GuideStore) and when it works for the
/// phone (GuideRemote). Screen points are global, top-left origin, as Accessibility gives them.
@MainActor
enum GuideHands {
    /// Presses what's at `point`: through Accessibility (the pressable thing there, or what it's
    /// inside) when it can, else with a click. True when Accessibility pressed it.
    @discardableResult
    static func press(at point: CGPoint, pid: pid_t?) -> Bool {
        if let pid, var node = element(at: point, pid: pid) {
            for _ in 0..<6 {
                var actions: CFArray?
                AXUIElementCopyActionNames(node, &actions)
                if let names = actions as? [String], names.contains(kAXPressAction as String) {
                    if AXUIElementPerformAction(node, kAXPressAction as CFString) == .success { return true }
                    break
                }
                guard let parent: AXUIElement = AXReader.value(node, kAXParentAttribute) else { break }
                node = parent
            }
        }
        click(at: point)
        return false
    }

    /// A click at `point` (with keys held, for ⌘-click and ⇧-click), and the pointer back where it was.
    static func click(at point: CGPoint, holding flags: CGEventFlags = []) {
        let home = mouse
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: keys, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        CGEvent(mouseEventSource: keys, mouseType: .mouseMoved, mouseCursorPosition: home, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// Two clicks the system counts as a double-click (opening a file or folder).
    static func doubleClick(at point: CGPoint) {
        let home = mouse
        CGEvent(mouseEventSource: keys, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(30_000)
        for count in [1, 2] {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: keys, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
                event?.post(tap: .cghidEventTap)
                usleep(20_000)
            }
            usleep(60_000)
        }
        CGEvent(mouseEventSource: keys, mouseType: .mouseMoved, mouseCursorPosition: home, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// A right-click, for a control's menu. The pointer stays (the menu opens there).
    static func rightClick(at point: CGPoint) {
        for type in [CGEventType.mouseMoved, .rightMouseDown, .rightMouseUp] {
            CGEvent(mouseEventSource: keys, mouseType: type, mouseCursorPosition: point, mouseButton: .right)?.post(tap: .cghidEventTap)
            usleep(40_000)
        }
    }

    /// Presses at `from`, moves to `to` in steps (apps want to see the drag happen), lets go there.
    static func drag(from: CGPoint, to: CGPoint) {
        let home = mouse
        func post(_ type: CGEventType, _ p: CGPoint) {
            CGEvent(mouseEventSource: keys, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, from)
        usleep(60_000)
        post(.leftMouseDown, from)
        usleep(120_000)
        let steps = 24
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            usleep(16_000)
        }
        usleep(150_000) // Drop targets highlight before they accept.
        post(.leftMouseUp, to)
        usleep(60_000)
        post(.mouseMoved, home)
    }

    /// "command", "command+shift": the keys to hold while clicking. Nil when one isn't a modifier.
    nonisolated static func modifiers(_ text: String) -> CGEventFlags? {
        var flags: CGEventFlags = []
        for part in text.lowercased().split(whereSeparator: { $0 == "+" || $0 == " " }) {
            switch part {
            case "command", "cmd", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "option", "opt", "alt", "⌥": flags.insert(.maskAlternate)
            case "control", "ctrl", "⌃": flags.insert(.maskControl)
            default: return nil
            }
        }
        return flags.isEmpty ? nil : flags
    }

    /// Whether the field at `point` is a password field (macOS marks them), which Guide never types into.
    static func isSecureField(at point: CGPoint, pid: pid_t?) -> Bool {
        guard let pid, let node = element(at: point, pid: pid) else { return false }
        let subrole: String? = AXReader.value(node, kAXSubroleAttribute)
        let role: String? = AXReader.value(node, kAXRoleAttribute)
        return subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField"
    }

    /// Keystrokes from their own state, so a modifier Guide (or anyone) just pressed can't ride
    /// along: typing "Notch" after ⌘A once went out as ⌘N and opened a new browser window.
    private static let keys = CGEventSource(stateID: .privateState)

    /// Clicks into the field at `point`, selects what's there, and types `text` over it. False,
    /// typing nothing, when no text field ends up with the keyboard (keystrokes would go to the
    /// page, where single keys can be shortcuts).
    static func type(_ text: String, at point: CGPoint, pid: pid_t?) -> Bool {
        if let pid { NSRunningApplication(processIdentifier: pid)?.activate() }
        usleep(120_000)
        click(at: point)
        usleep(200_000)
        if let pid, !focusTextInput(pid: pid, at: point) { return false }
        // Select what's there to type over it, only when something is: in an empty Gmail To
        // field ⌘A selects the address chips instead, and the keyboard leaves the input.
        if let pid, !focusedText(pid: pid).isEmpty {
            _ = key("command+a")
            usleep(80_000)
            guard focusTextInput(pid: pid, at: point) else { return false }
        }
        type(text)
        return true
    }

    /// Puts the keyboard in a text input and says whether it's there: the one already focused,
    /// one inside what's focused, or the one at `point` (or inside it). Gmail's To field takes a
    /// click on the list around its address chips: typing there goes nowhere, so the input inside
    /// gets the focus.
    static func focusTextInput(pid: pid_t, at point: CGPoint? = nil) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        if let focused: AXUIElement = AXReader.value(app, kAXFocusedUIElementAttribute) {
            if isTextInput(focused) || (AXReader.value(focused, "AXEditableAncestor") as AXUIElement?) != nil { return true }
            if let inner = textInput(in: focused, depth: 3) { return focus(inner, app: app) }
        }
        if let point, let hit = element(at: point, pid: pid) {
            if isTextInput(hit) { return focus(hit, app: app) }
            if let inner = textInput(in: hit, depth: 3) { return focus(inner, app: app) }
        }
        return false
    }

    /// What's in the field with the cursor ("" when it's empty or can't be read).
    static func focusedText(pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        guard let focused: AXUIElement = AXReader.value(app, kAXFocusedUIElementAttribute) else { return "" }
        return (AXReader.value(focused, kAXValueAttribute) as String?) ?? ""
    }

    private static func focus(_ element: AXUIElement, app: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        usleep(150_000)
        guard let now: AXUIElement = AXReader.value(app, kAXFocusedUIElementAttribute) else { return false }
        return isTextInput(now) || (AXReader.value(now, "AXEditableAncestor") as AXUIElement?) != nil
    }

    private static func isTextInput(_ element: AXUIElement) -> Bool {
        let role: String? = AXReader.value(element, kAXRoleAttribute)
        if let role, ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField"].contains(role) { return true }
        guard role != "AXButton", role != "AXCheckBox", role != "AXSlider", role != "AXList" else { return false }
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func textInput(in element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth > 0, let children: [AXUIElement] = AXReader.value(element, kAXChildrenAttribute) else { return nil }
        for child in children.prefix(20) {
            if isTextInput(child) { return child }
            if let inner = textInput(in: child, depth: depth - 1) { return inner }
        }
        return nil
    }

    /// Whether the field with the cursor is a password field.
    static func focusIsSecure(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard let focused: AXUIElement = AXReader.value(app, kAXFocusedUIElementAttribute) else { return false }
        let subrole: String? = AXReader.value(focused, kAXSubroleAttribute)
        let role: String? = AXReader.value(focused, kAXRoleAttribute)
        return subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField"
    }

    /// Types `text` where the keyboard is, a character at a time, with no modifiers. A line break
    /// goes as Return (a web field ignores a typed one).
    static func type(_ text: String) {
        for character in text {
            if character == "\n" || character == "\r\n" {
                _ = key("return")
                usleep(8_000)
                continue
            }
            let units = Array(String(character).utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: keys, virtualKey: 0, keyDown: down)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
            usleep(8_000)
        }
    }

    /// Presses a key or shortcut written as words: "return", "command+shift+n", "cmd+l", "down".
    /// False when it isn't one it knows.
    @discardableResult
    static func key(_ combo: String) -> Bool {
        guard let (code, flags) = parse(combo) else { return false }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: keys, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            usleep(20_000)
        }
        return true
    }

    nonisolated static func parse(_ combo: String) -> (CGKeyCode, CGEventFlags)? {
        let parts = combo.lowercased().split(whereSeparator: { $0 == "+" || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let name = parts.last else { return nil }
        var flags: CGEventFlags = []
        for modifier in parts.dropLast() {
            switch modifier {
            case "command", "cmd", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "option", "opt", "alt", "⌥": flags.insert(.maskAlternate)
            case "control", "ctrl", "⌃": flags.insert(.maskControl)
            default: return nil
            }
        }
        guard let code = keyCodes[name] else { return nil }
        return (code, flags)
    }

    /// US keyboard key codes.
    nonisolated private static let keyCodes: [String: CGKeyCode] = {
        var map: [String: CGKeyCode] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
            "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
            "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
            "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
            "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
            "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "left": 123, "right": 124, "down": 125, "up": 126,
        ]
        for (i, code) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].enumerated() { map["f\(i + 1)"] = CGKeyCode(code) }
        return map
    }()

    /// Scrolls the area under `point` by most of a screenful.
    static func scroll(at point: CGPoint, down: Bool) {
        let home = mouse
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(40_000)
        for _ in 0..<4 {
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(down ? -120 : 120), wheel2: 0, wheel3: 0)?
                .post(tap: .cghidEventTap)
            usleep(30_000)
        }
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: home, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// Opens a web address in the default browser, or an app by name. False when it's neither.
    @discardableResult
    static func open(_ target: String) -> Bool {
        let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = webAddress(target) { return NSWorkspace.shared.open(url) }
        // A folder (in Finder) or a file (in its app), in the home folder: "~/Desktop/Receipts",
        // "/Users/…", "file:///Users/…".
        let path = target.hasPrefix("file://") ? (URL(string: target)?.path ?? target) : target
        if path.hasPrefix("~") || path.hasPrefix("/"), let url = try? GuideFiles.url(path) {
            return FileManager.default.fileExists(atPath: url.path) && NSWorkspace.shared.open(url)
        }
        guard let app = application(named: target) else { return false }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
        return true
    }

    /// An app by its name, wherever it lives (Finder is in /System/Library/CoreServices).
    static func application(named name: String) -> URL? {
        let name = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        let known: [String: String] = ["finder": "com.apple.finder", "system settings": "com.apple.systempreferences",
                                       "system preferences": "com.apple.systempreferences", "safari": "com.apple.Safari"]
        if let id = known[name.lowercased()], let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        let fm = FileManager.default
        for folder in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                       "/System/Library/CoreServices", NSHomeDirectory() + "/Applications"] {
            let path = "\(folder)/\(name).app"
            if fm.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        }
        // Running already under that name (an app somewhere else).
        return NSWorkspace.shared.runningApplications.first { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }?.bundleURL
    }

    /// "https://example.com/x", or "example.com/x" taken as https.
    nonisolated static func webAddress(_ text: String) -> URL? {
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil { return url }
        let bare = text.split(separator: "/").first.map(String.init) ?? ""
        guard !text.contains(" "), bare.contains("."), bare.split(separator: ".").last.map({ $0.count >= 2 && $0.allSatisfy(\.isLetter) }) == true else { return nil }
        return URL(string: "https://" + text)
    }

    private static func element(at point: CGPoint, pid: pid_t) -> AXUIElement? {
        var hit: AXUIElement?
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success else { return nil }
        return hit
    }

    private static var mouse: CGPoint {
        let back = NSEvent.mouseLocation
        return CGPoint(x: back.x, y: (NSScreen.screens.first?.frame.height ?? 0) - back.y)
    }
}
