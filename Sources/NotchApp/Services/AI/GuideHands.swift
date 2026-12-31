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
        return isSecure(node)
    }

    static func isSecure(_ element: AXUIElement) -> Bool {
        let subrole: String? = AXReader.value(element, kAXSubroleAttribute)
        let role: String? = AXReader.value(element, kAXRoleAttribute)
        return subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField"
    }

    /// Keystrokes from their own state, so a modifier Guide (or anyone) just pressed can't ride
    /// along: typing "Notch" after ⌘A once went out as ⌘N and opened a new browser window.
    private static let keys = CGEventSource(stateID: .privateState)

    enum Typed { case done, noField, password }

    /// Clicks into the field at `point`, selects what's there, and types `text` over it. Types
    /// nothing when no text field ends up with the keyboard (keystrokes would go to the page, where
    /// single keys can be shortcuts), or a password field does.
    static func type(_ text: String, at point: CGPoint, pid: pid_t?) -> Typed {
        guard let pid else { return .noField }
        NSRunningApplication(processIdentifier: pid)?.activate()
        usleep(120_000)
        click(at: point)
        usleep(200_000)
        guard focusTextInput(pid: pid, at: point) else { return .noField }
        if focusIsSecure(pid: pid) { return .password }
        // Select what's there to type over it, only when something is: in an empty Gmail To
        // field ⌘A selects the address chips instead, and the keyboard leaves the input.
        if !focusedText(pid: pid).isEmpty {
            _ = key("command+a")
            usleep(80_000)
            guard focusTextInput(pid: pid, at: point) else { return .noField }
        }
        return type(text, pid: pid)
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

    /// The name of the control at a point, or of what it's inside (a button's own icon has none).
    static func name(at point: CGPoint, pid: pid_t?) -> String? {
        guard let pid, var node = element(at: point, pid: pid) else { return nil }
        for _ in 0..<4 {
            let role: String? = AXReader.value(node, kAXRoleAttribute)
            guard let role, !["AXWindow", "AXWebArea", "AXApplication", "AXScrollArea"].contains(role) else { return nil }
            for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                if let text: String = AXReader.value(node, attribute), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
            }
            if role == "AXStaticText", let text: String = AXReader.value(node, kAXValueAttribute), !text.isEmpty { return text }
            guard let parent: AXUIElement = AXReader.value(node, kAXParentAttribute) else { return nil }
            node = parent
        }
        return nil
    }

    /// What has the keyboard in an app, as far as Return goes. `after`: what Guide just did, oldest first.
    static func focus(pid: pid_t, app bundleID: String?, after done: [GuideAction.Kind]) -> GuideRisk.Place.Focus {
        let app = AXUIElementCreateApplication(pid)
        guard let focused: AXUIElement = AXReader.value(app, kAXFocusedUIElementAttribute), isTextInput(focused) else { return .other }
        let subrole: String? = AXReader.value(focused, kAXSubroleAttribute)
        let role: String? = AXReader.value(focused, kAXRoleAttribute)
        if role == "AXSearchField" || subrole == (kAXSearchFieldSubrole as String) { return .search }
        let kind = AppContext.kind(of: bundleID)
        if kind == .browser {
            guard isInPage(focused) else { return .address(AXReader.value(focused, kAXValueAttribute) ?? "") }
            // A page can call its box anything, but it can read what's typed into it already.
            let names: [String] = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].compactMap { AXReader.value(focused, $0) }
            if names.contains(where: isSearchName) { return .search }
        }
        if kind == .chat, justOpenedSwitcher(done) { return .switcher }
        return .text
    }

    private static func isInPage(_ element: AXUIElement) -> Bool {
        var node = element
        for _ in 0..<60 {
            if (AXReader.value(node, kAXRoleAttribute) as String?) == "AXWebArea" { return true }
            guard let parent: AXUIElement = AXReader.value(node, kAXParentAttribute) else { return false }
            node = parent
        }
        return true
    }

    /// "Search Amazon", "Suche", "検索".
    nonisolated static func isSearchName(_ name: String) -> Bool {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        let words = Set(folded.split { !$0.isLetter }.map(String.init))
        return !words.isDisjoint(with: ["search", "suche", "suchen", "buscar", "busca", "rechercher", "recherche", "cerca", "zoeken", "zoek",
                                        "pesquisar", "pesquisa", "sok", "szukaj", "hledat", "ara", "поиск", "пошук"])
            || ["搜索", "搜尋", "検索", "검색"].contains { name.contains($0) }
    }

    /// ⌘K, then a name typed on one line, and nothing before that which could have closed the box again.
    nonisolated static func justOpenedSwitcher(_ done: [GuideAction.Kind]) -> Bool {
        func isSwitch(_ kind: GuideAction.Kind) -> Bool {
            guard case .key(let combo) = kind, let (code, flags) = parse(combo) else { return false }
            return code == 40 && flags == .maskCommand
        }
        guard done.count >= 2, isSwitch(done[done.count - 2]), done.count < 3 || !isSwitch(done[done.count - 3]) else { return false }
        guard case .typeHere(let text) = done[done.count - 1] else { return false }
        return text.count <= 60 && !text.contains(where: \.isNewline)
    }

    /// Whether the field with the cursor is a password field.
    static func focusIsSecure(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard let focused: AXUIElement = AXReader.value(app, kAXFocusedUIElementAttribute) else { return false }
        return isSecure(focused)
    }

    /// What has the keyboard in an app, by kind and name ("text area Message Sam").
    static func focusName(pid: pid_t) -> (kind: String, label: String)? {
        let app = AXUIElementCreateApplication(pid)
        return (AXReader.value(app, kAXFocusedUIElementAttribute) as AXUIElement?).flatMap(ScreenElements.control)
    }

    /// Types where the cursor already is, if that's a text field.
    static func typeHere(_ text: String, pid: pid_t) -> Typed {
        if focusIsSecure(pid: pid) { return .password }
        guard focusTextInput(pid: pid) else { return .noField }
        return type(text, pid: pid)
    }

    /// Types `text` where the keyboard is, a character at a time, with no modifiers. A line break
    /// goes as Return (a web field ignores a typed one). Looks before each one: a page can move the
    /// cursor on to its password field in the middle of a word.
    private static func type(_ text: String, pid: pid_t) -> Typed {
        for character in text {
            if focusIsSecure(pid: pid) { return .password }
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
        return .done
    }

    /// Whether a key puts something into the field with the cursor (a letter, ⌘V), rather than
    /// leaving it or sending what's there.
    nonisolated static func writes(_ combo: String) -> Bool {
        guard let (code, flags) = parse(combo) else { return false }
        if flags.contains(.maskCommand) || flags.contains(.maskControl) { return code == keyCodes["v"] || code == keyCodes["y"] }
        let name = keyCodes.first { $0.value == code }?.key ?? ""
        return name.count == 1 || code == keyCodes["space"]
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

    static func element(at point: CGPoint, pid: pid_t) -> AXUIElement? {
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
