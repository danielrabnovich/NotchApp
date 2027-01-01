import AppKit
import ApplicationServices
import ScreenCaptureKit

/// A control on screen a Guide reply can point at: a button, menu, field, tab, link or sidebar row,
/// with where it is. Numbered for the model, so pointing works with any model, even one that can't
/// see the picture: it names the control, and the frame comes from the app itself, exactly.
struct ScreenElement: Sendable, Equatable {
    let id: Int
    /// "button", "menu", "text field"…
    let kind: String
    let label: String
    /// Global screen coordinates, origin at the main display's top left (as Accessibility gives them).
    let frame: CGRect
    /// In the window but scrolled out of view (above or below): the way to bring it back.
    var hidden: HiddenControl? = nil
}

/// A control scrolled out of view, and the scroll area it's in, so pointing at it can scroll it
/// into view first.
struct HiddenControl: @unchecked Sendable, Equatable {
    let element: AXUIElement
    /// The visible part of the scroll area it's in.
    let viewport: CGRect
    /// Where it is from the visible part: "above", "below", "left" or "right".
    let side: String

    static func == (a: HiddenControl, b: HiddenControl) -> Bool { CFEqual(a.element, b.element) && a.viewport == b.viewport }

    /// Scrolls it into view and gives its frame there, or nil if it couldn't be brought into view.
    /// Asks the app first (Accessibility's scroll-to-visible); an app that doesn't do that gets the
    /// scroll wheel turned over the area, as a person would.
    @MainActor func reveal() async -> CGRect? {
        func visible() -> CGRect? {
            guard let f = ScreenElements.frame(of: element) else { return nil }
            return viewport.insetBy(dx: -2, dy: -2).contains(CGPoint(x: f.midX, y: f.midY)) ? f : nil
        }
        if AXUIElementPerformAction(element, "AXScrollToVisible" as CFString) == .success {
            try? await Task.sleep(for: .milliseconds(250))
            if let f = visible() { return f }
        }
        let over = CGPoint(x: viewport.midX, y: viewport.midY)
        let back = NSEvent.mouseLocation
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: over, mouseButton: .left)?.post(tap: .cgSessionEventTap)
        defer {
            // The pointer goes back where they left it.
            let home = CGPoint(x: back.x, y: (NSScreen.screens.first?.frame.height ?? 0) - back.y)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: home, mouseButton: .left)?.post(tap: .cgSessionEventTap)
        }
        for _ in 0..<12 {
            guard let f = ScreenElements.frame(of: element) else { return nil }
            if let shown = visible() { return shown }
            // Up to most of a page at a time, toward it.
            let vertical = abs(f.midY - viewport.midY) > viewport.height / 2
            let dy = vertical ? max(-viewport.height * 0.8, min(viewport.height * 0.8, viewport.midY - f.midY)) : 0
            let dx = vertical ? 0 : max(-viewport.width * 0.8, min(viewport.width * 0.8, viewport.midX - f.midX))
            let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)
            wheel?.location = over
            wheel?.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(180))
        }
        return visible()
    }
}

/// What Guide looks at when asked something: the display the front window is on (a picture,
/// without NotchApp's own windows), the controls on it, and the window's text. In memory only.
struct GuideScene: @unchecked Sendable {
    let appName: String?
    /// The app looked at (whose controls are listed).
    var pid: pid_t? = nil
    let windowTitle: String?
    let location: String?
    let selection: String?
    let text: String
    let elements: [ScreenElement]
    /// What the picture shows (the display, or the area picked), in the same coordinates as the
    /// elements' frames.
    let display: CGRect
    /// They dragged over this part of the screen to ask about it; the picture shows only it.
    var picked = false
    /// The picture as sent, and its size in pixels (what a spot in it is measured in).
    let jpeg: Data?
    let imageSize: CGSize

    /// Nothing to see: the Mac is locked (Guide can still do file steps).
    static let locked = GuideScene(appName: nil, windowTitle: nil, location: nil, selection: nil, text: "", elements: [],
                                   display: .zero, jpeg: nil, imageSize: .zero)

    /// A spot in the picture, back on the screen (global, top-left origin).
    func screenPoint(x: Double, y: Double) -> CGPoint? {
        guard imageSize.width > 0, imageSize.height > 0,
              (0...imageSize.width + 2).contains(x), (0...imageSize.height + 2).contains(y) else { return nil }
        return CGPoint(x: display.minX + x / imageSize.width * display.width,
                       y: display.minY + y / imageSize.height * display.height)
    }

    /// A point on screen, as a spot in the picture (for the list the model reads).
    func imagePoint(_ p: CGPoint) -> CGPoint {
        guard display.width > 0, display.height > 0 else { return p }
        return CGPoint(x: (p.x - display.minX) / display.width * imageSize.width,
                       y: (p.y - display.minY) / display.height * imageSize.height)
    }

    /// The longest side of the picture sent. Current Claude models read up to 2576 px and answer in
    /// the picture's own pixels; this stays under the 1568 px older models and most vision models
    /// take without resizing (a resize the model doesn't know about would shift every spot).
    static let maxSide: CGFloat = 1568

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The scene as it is now. `picture: false` skips the capture (a model that can't see). With an
    /// `area` (global, top-left), only that part of the screen: its picture, and the controls in it.
    static func capture(picture: Bool, area: CGRect? = nil) async throws -> GuideScene {
        if picture, !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            throw Failure(message: "Guide needs Screen Recording to see your screen. Turn NotchApp on there, then reopen NotchApp.")
        }
        // The app whose window is under the area, else the one in front.
        let app = await MainActor.run { area.flatMap { appOwningWindow(at: CGPoint(x: $0.midX, y: $0.midY)) } ?? FrontmostTracker.shared.userApp }
        let pid = app?.processIdentifier
        let mouse = await MainActor.run { NSEvent.mouseLocation }

        // Accessibility: the window's text, and its controls (each time-boxed, side by side).
        async let read = Task.detached(priority: .userInitiated) { pid.flatMap { AXReader.read(pid: $0) } }.value
        async let windowFrame = Task.detached(priority: .userInitiated) { pid.flatMap { ScreenElements.focusedWindowFrame(pid: $0) } }.value
        let frame = await windowFrame
        let displayID = area.map { Self.displayID(containing: $0, mouse: mouse) } ?? Self.displayID(containing: frame, mouse: mouse)
        let screen = CGDisplayBounds(displayID)
        let shown = area.map { $0.intersection(screen) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0.integral } ?? screen
        let display = shown
        async let controls = Task.detached(priority: .userInitiated) { pid.map { ScreenElements.read(pid: $0, on: display) } ?? [] }.value

        var jpeg: Data?
        var size = CGSize(width: shown.width, height: shown.height)
        if picture {
            let scale = min(Self.maxSide / max(shown.width, shown.height), 2)
            size = CGSize(width: (shown.width * scale).rounded(), height: (shown.height * scale).rounded())
            let source = area == nil ? nil : shown.offsetBy(dx: -screen.minX, dy: -screen.minY)
            if let image = try await Self.picture(of: displayID, size: size, source: source) {
                jpeg = ScreenQuestion.jpeg(image, maxSide: Int(Self.maxSide))
                size = CGSize(width: image.width, height: image.height)
            }
        }
        let ax = await read
        var scene = GuideScene(appName: app?.localizedName, windowTitle: ax?.title, location: ax?.location, selection: ax?.selection,
                          text: ax?.text ?? "", elements: await controls, display: display, picked: area != nil, jpeg: jpeg, imageSize: size)
        scene.pid = pid
        return scene
    }

    /// The owner of the topmost ordinary window at a point (global, top-left), not NotchApp.
    @MainActor static func appOwningWindow(at point: CGPoint) -> NSRunningApplication? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  bounds.contains(point) else { continue }
            return NSRunningApplication(processIdentifier: pid)
        }
        return nil
    }

    /// The topmost ordinary window's frame at a point (global, top-left), not NotchApp's.
    @MainActor static func windowFrame(at point: CGPoint) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  bounds.contains(point) else { continue }
            return bounds
        }
        return nil
    }

    /// The display most of the front window is on, else the one under the pointer.
    private static func displayID(containing window: CGRect?, mouse: NSPoint) -> CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        let displays = ids.prefix(Int(count))
        if let window, !window.isEmpty,
           let best = displays.max(by: { area(CGDisplayBounds($0).intersection(window)) < area(CGDisplayBounds($1).intersection(window)) }),
           area(CGDisplayBounds(best).intersection(window)) > 0 {
            return best
        }
        // The pointer, in the same top-left coordinates.
        let top = (NSScreen.screens.first?.frame.height ?? 0) - mouse.y
        let p = CGPoint(x: mouse.x, y: top)
        return displays.first { CGDisplayBounds($0).contains(p) } ?? CGMainDisplayID()
    }

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }

    /// The display without NotchApp's windows (the notch, the pointer), at `size` pixels.
    private static func picture(of displayID: CGDirectDisplayID, size: CGSize, source: CGRect? = nil) async throws -> CGImage? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else { return nil }
        let mine = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.showsCursor = false
        // Just the area picked, in the display's own points.
        if let source { config.sourceRect = source }
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// What the model reads about the screen: where it is, the controls, then the window's text.
    func describe(vision: Bool) -> String {
        var lines: [String] = []
        if let appName { lines.append("App in front: \(appName)") }
        if let windowTitle, !windowTitle.isEmpty { lines.append("Window: \(windowTitle)") }
        if let location { lines.append("Address: \(location)") }
        if let selection, !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Selected text: \(selection.prefix(1500))")
        }
        if picked {
            lines.append("They dragged a box over part of the screen to ask about it: the question is about what's in that box. "
                + (vision ? "The screenshot shows only that part, and" : "Only") + " the controls inside it are listed.")
        }
        if vision { lines.append("Screenshot: \(Int(imageSize.width))×\(Int(imageSize.height)) pixels") }
        if !elements.isEmpty {
            lines.append("")
            lines.append("Controls on screen (number, kind, name, centre\(vision ? " in screenshot pixels" : " on a \(Int(imageSize.width))×\(Int(imageSize.height)) screen")):")
            for e in elements where e.hidden == nil {
                let c = imagePoint(CGPoint(x: e.frame.midX, y: e.frame.midY))
                lines.append("#\(e.id) \(e.kind) \"\(e.label)\" (\(Int(c.x)),\(Int(c.y)))")
            }
            let hidden = elements.filter { $0.hidden != nil }
            if !hidden.isEmpty {
                lines.append("")
                lines.append("In the window but scrolled out of view (you can point at these too: Guide scrolls them into view first):")
                for e in hidden { lines.append("#\(e.id) \(e.kind) \"\(e.label)\" (scrolled out of view, \(e.hidden!.side))") }
            }
        }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            lines.append("")
            lines.append("Text in the window\(vision ? " (as the app reports it)" : ""):")
            lines.append(String(body.prefix(vision ? 2500 : 6000)))
        }
        return lines.joined(separator: "\n")
    }
}

/// Reads the controls of an app's focused window and its menu bar through Accessibility, with
/// their frames, for pointing at. Time-boxed and capped, so a huge web page can't hold things up.
enum ScreenElements {
    private static let timeLimit: TimeInterval = 0.45
    private static let nodeLimit = 5_000
    static let limit = 160
    /// Controls scrolled out of view that are offered too.
    static let hiddenLimit = 30
    /// Added to the name of the field with the cursor, for the model.
    static let cursorMark = " (has the cursor)"

    /// How far a frame is outside a visible area (0 inside).
    private static func distance(_ f: CGRect, _ area: CGRect) -> CGFloat {
        let dx = max(area.minX - f.midX, 0, f.midX - area.maxX)
        let dy = max(area.minY - f.midY, 0, f.midY - area.maxY)
        return hypot(dx, dy)
    }

    /// The kinds worth pointing at, by Accessibility role.
    private static let kinds: [String: String] = [
        "AXButton": "button", "AXMenuButton": "menu button", "AXPopUpButton": "pop-up menu", "AXCheckBox": "checkbox",
        "AXRadioButton": "option", "AXTextField": "text field", "AXTextArea": "text area", "AXComboBox": "combo box",
        "AXSlider": "slider", "AXLink": "link", "AXDisclosureTriangle": "disclosure", "AXIncrementor": "stepper",
        "AXMenuBarItem": "menu", "AXMenuItem": "menu item", "AXRow": "row", "AXTab": "tab", "AXSegmentedControl": "segmented control",
        "AXColorWell": "color well", "AXDateField": "date field", "AXSearchField": "search field",
    ]
    /// Insides of these are chrome, not more controls.
    private static let leaves: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton",
                                              "AXTextField", "AXComboBox", "AXSlider", "AXLink", "AXIncrementor", "AXDisclosureTriangle"]

    static func focusedWindowFrame(pid: pid_t) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let window: AXUIElement = AXReader.value(app, kAXFocusedWindowAttribute) ?? AXReader.value(app, kAXMainWindowAttribute) else { return nil }
        return frame(of: window)
    }

    /// The app's menu bar titles, then its focused window's controls (and any open menu or sheet),
    /// those whose middle is visible on `display`.
    static func read(pid: pid_t, on display: CGRect) -> [ScreenElement] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let deadline = Date().addingTimeInterval(timeLimit)
        var found: [(kind: String, label: String, frame: CGRect, web: AXUIElement?)] = []
        var hidden: [(kind: String, label: String, frame: CGRect, control: HiddenControl)] = []
        // A menu window of the app's on screen (a pop-up, a button's menu): worth looking for its items.
        let menuOpen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.popUpMenuWindow))
        }
        var seen = Set<String>()
        var nodes = 0

        func add(_ kind: String, _ label: String, _ frame: CGRect, web: AXUIElement? = nil) {
            // The same control reported twice (a link around its own text).
            let key = "\(kind)|\(label)|\(Int(frame.midX))|\(Int(frame.midY))"
            guard seen.insert(key).inserted else { return }
            found.append((kind, label, frame, web))
        }

        /// `scroller`: the visible part of the innermost scroll area this is in, if any. A control
        /// outside it is scrolled out of view, and kept apart (it can be scrolled back).
        func walk(_ element: AXUIElement, clip: CGRect, scroller: CGRect?, depth: Int, web: Bool = false) {
            guard depth < 50, nodes < nodeLimit, found.count < limit * 2, Date() < deadline else { return }
            nodes += 1
            let role: String = AXReader.value(element, kAXRoleAttribute) ?? ""
            var clip = clip, scroller = scroller
            let web = web || role == "AXWebArea"
            if role == "AXScrollArea" || role == "AXWebArea" || role == "AXList" || role == "AXOutline", let f = frame(of: element) {
                let inner = clip.intersection(f)
                if inner.isNull || inner.isEmpty {
                    // A scroll area that's itself out of view: only reachable by scrolling its parent.
                    guard scroller != nil else { return }
                } else {
                    clip = inner
                    if role == "AXScrollArea" || role == "AXWebArea" { scroller = inner }
                }
            }
            if let kind = kind(of: element, role: role), let f = frame(of: element), f.width >= 4, f.height >= 4 {
                let middle = CGPoint(x: f.midX, y: f.midY)
                if clip.contains(middle) {
                    if let label = label(of: element, role: role) { add(kind, label, f, web: web ? element : nil) }
                } else if let scroller, hidden.count < hiddenLimit * 3,
                          abs(f.midY - scroller.midY) < scroller.height * 6, abs(f.midX - scroller.midX) < scroller.width * 3,
                          let label = label(of: element, role: role) {
                    let side = f.midY < scroller.minY ? "above" : f.midY > scroller.maxY ? "below" : f.midX < scroller.minX ? "left" : "right"
                    hidden.append((kind, label, f, HiddenControl(element: element, viewport: scroller, side: side)))
                }
            }
            if menuOpen, role == "AXPopUpButton" || role == "AXMenuButton" || role == "AXButton" {
                // Its menu, while it's open: the choices are on screen, over everything.
                for menu in (AXReader.value(element, kAXChildrenAttribute) as [AXUIElement]? ?? [])
                where (AXReader.value(menu, kAXRoleAttribute) as String?) == "AXMenu" && isShown(menu) {
                    walk(menu, clip: display, scroller: nil, depth: depth + 1)
                }
            }
            guard !leaves.contains(role), let children: [AXUIElement] = AXReader.value(element, kAXChildrenAttribute) else { return }
            for child in children { walk(child, clip: clip, scroller: scroller, depth: depth + 1, web: web) }
        }

        // The field with the cursor first: on a long page (Gmail's inbox) the list fills up with
        // what's above it before the walk gets to a compose window's fields.
        if let focused: AXUIElement = AXReader.value(app, kAXFocusedUIElementAttribute) {
            let role: String = AXReader.value(focused, kAXRoleAttribute) ?? ""
            if let kind = kind(of: focused, role: role), let f = frame(of: focused), f.width >= 4, f.height >= 4,
               display.contains(CGPoint(x: f.midX, y: f.midY)) {
                add(kind, (label(of: focused, role: role) ?? kind) + cursorMark, f)
            }
        }

        // The menu bar's titles (File, Edit, View…): many answers start there.
        if let bar: AXUIElement = AXReader.value(app, kAXMenuBarAttribute),
           let items: [AXUIElement] = AXReader.value(bar, kAXChildrenAttribute) {
            for item in items.dropFirst() { // the Apple menu
                guard let title: String = AXReader.value(item, kAXTitleAttribute), !title.isEmpty, let f = frame(of: item),
                      display.contains(CGPoint(x: f.midX, y: f.midY)) else { continue }
                add("menu", title, f)
                // A menu that's open right now: its items are on screen too.
                if (AXReader.value(item, kAXSelectedAttribute) as Bool?) == true,
                   let open: [AXUIElement] = AXReader.value(item, kAXChildrenAttribute), let menu = open.first, isShown(menu) {
                    walk(menu, clip: display, scroller: nil, depth: 1)
                }
            }
        }
        // A menu open on its own (a right-click menu, some pop-ups): the app's top-level children.
        for menu in (AXReader.value(app, kAXChildrenAttribute) as [AXUIElement]? ?? [])
        where (AXReader.value(menu, kAXRoleAttribute) as String?) == "AXMenu" && isShown(menu) {
            walk(menu, clip: display, scroller: nil, depth: 1)
        }
        // The focused window, and any other window of the app on this display (a palette, a sheet).
        var windows: [AXUIElement] = []
        if let focused: AXUIElement = AXReader.value(app, kAXFocusedWindowAttribute) { windows.append(focused) }
        for w in (AXReader.value(app, kAXWindowsAttribute) as [AXUIElement]? ?? []) where !windows.contains(where: { CFEqual($0, w) }) {
            windows.append(w)
        }
        for window in windows.prefix(4) {
            guard let f = frame(of: window), f.intersects(display) else { continue }
            walk(window, clip: display.intersection(f), scroller: nil, depth: 0)
        }

        // A web page reports parts of itself that aren't showing (a menu slid away, a layer behind
        // another): what's really at a control's middle has to be it, or inside it.
        let onTop = found.filter { item in
            guard let element = item.web else { return true }
            return isOnTop(element, at: CGPoint(x: item.frame.midX, y: item.frame.midY), app: app)
        }
        // Discord keeps an empty layer over its whole page, so none of its controls pass: then the test
        // says nothing. (Over a dialog's backdrop, the dialog's own controls do pass.)
        if onTop.contains(where: { $0.web != nil }) || !found.contains(where: { $0.web != nil }) { found = onTop }

        // Too many: the menu bar, then the rest in the order they were found (top of the window first).
        var kept = found
        if kept.count > limit {
            let menus = kept.filter { $0.kind == "menu" }
            let rest = kept.filter { $0.kind != "menu" }.prefix(limit - menus.count)
            kept = menus + rest
        }
        var elements = kept.enumerated().map { ScreenElement(id: $0.offset + 1, kind: $0.element.kind, label: $0.element.label, frame: $0.element.frame) }
        // Out of view: the nearest ones (the next screenful is what they'd scroll to), labelled
        // ones that aren't a repeat of something already in view.
        let shownLabels = Set(kept.map { "\($0.kind)|\($0.label)" })
        let near = hidden
            .filter { !shownLabels.contains("\($0.kind)|\($0.label)") && !$0.label.isEmpty }
            .sorted { distance($0.frame, $0.control.viewport) < distance($1.frame, $1.control.viewport) }
        var hiddenSeen = Set<String>()
        for h in near where hiddenSeen.insert("\(h.kind)|\(h.label)").inserted {
            guard hiddenSeen.count <= hiddenLimit else { break }
            elements.append(ScreenElement(id: elements.count + 1, kind: h.kind, label: h.label, frame: h.frame, hidden: h.control))
        }
        return elements
    }

    /// Whether what the app has at `point` is `element` or something inside it.
    private static func isOnTop(_ element: AXUIElement, at point: CGPoint, app: AXUIElement) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, var node = hit else {
            return true // can't tell: keep it
        }
        for _ in 0..<6 {
            if CFEqual(node, element) { return true }
            guard let parent: AXUIElement = AXReader.value(node, kAXParentAttribute) else { return false }
            node = parent
        }
        return false
    }

    private static func isShown(_ menu: AXUIElement) -> Bool {
        guard let f = frame(of: menu) else { return false }
        return f.width > 10 && f.height > 10
    }

    private static func kind(of element: AXUIElement, role: String) -> String? {
        if role == "AXTextField", (AXReader.value(element, kAXSubroleAttribute) as String?) == "AXSearchField" { return "search field" }
        if role == "AXRadioButton", (AXReader.value(element, kAXSubroleAttribute) as String?) == "AXTabButton" { return "tab" }
        return kinds[role]
    }

    /// What a control is and what it's called now, as the list would have it.
    static func control(_ element: AXUIElement) -> (kind: String, label: String)? {
        let role: String = AXReader.value(element, kAXRoleAttribute) ?? ""
        guard let kind = kind(of: element, role: role) else { return nil }
        return (kind, label(of: element, role: role) ?? kind)
    }

    /// The frame of the control of this kind and name at a point (what's hit can be the text inside it).
    static func frame(of kind: String, named label: String, at point: CGPoint, pid: pid_t) -> CGRect? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(pid), Float(point.x), Float(point.y), &hit) == .success,
              var node = hit else { return nil }
        for _ in 0..<6 {
            if let found = control(node), found.kind == kind, found.label == label { return frame(of: node) }
            guard let parent: AXUIElement = AXReader.value(node, kAXParentAttribute) else { return nil }
            node = parent
        }
        return nil
    }

    /// What the control is called: its title, description, the label beside it, its placeholder,
    /// or (a row, a link) the text inside it. Nil when it has no name at all.
    private static func label(of element: AXUIElement, role: String) -> String? {
        func clean(_ s: String?) -> String? {
            guard let s = s?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s.count > 60 ? String(s.prefix(57)) + "…" : s
        }
        // The window's own buttons have no title, only what they are.
        switch AXReader.value(element, kAXSubroleAttribute) as String? {
        case "AXCloseButton": return "close window"
        case "AXMinimizeButton": return "minimize window"
        case "AXFullScreenButton", "AXZoomButton": return "full screen"
        default: break
        }
        if let t = clean(AXReader.value(element, kAXTitleAttribute)) { return t }
        if let d = clean(AXReader.value(element, kAXDescriptionAttribute)) { return d }
        if let titled: AXUIElement = AXReader.value(element, kAXTitleUIElementAttribute),
           let t = clean(AXReader.value(titled, kAXValueAttribute)) { return t }
        if ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) {
            if let p = clean(AXReader.value(element, kAXPlaceholderValueAttribute)) { return p }
            if let h = clean(AXReader.value(element, kAXHelpAttribute)) { return h }
            return role == "AXTextArea" ? nil : "text field"
        }
        if ["AXRow", "AXLink", "AXButton", "AXCheckBox", "AXRadioButton"].contains(role), let t = innerText(element, depth: 0) { return clean(t) }
        if let h = clean(AXReader.value(element, kAXHelpAttribute)) { return h }
        if role == "AXCheckBox" || role == "AXRadioButton", let v = clean((AXReader.value(element, kAXValueAttribute) as Any?).map { "\($0)" }) { return v }
        return nil
    }

    /// The first bit of text inside (a sidebar row's name), a few levels down at most.
    private static func innerText(_ element: AXUIElement, depth: Int) -> String? {
        guard depth < 4, let children: [AXUIElement] = AXReader.value(element, kAXChildrenAttribute) else { return nil }
        for child in children.prefix(6) {
            let role: String = AXReader.value(child, kAXRoleAttribute) ?? ""
            if role == "AXStaticText", let v: String = AXReader.value(child, kAXValueAttribute),
               !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return v }
            if let d: String = AXReader.value(child, kAXDescriptionAttribute), !d.isEmpty, role == "AXImage" { return d }
            if let t = innerText(child, depth: depth + 1) { return t }
        }
        return nil
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef, CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &p), AXValueGetValue(sizeRef as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
}
