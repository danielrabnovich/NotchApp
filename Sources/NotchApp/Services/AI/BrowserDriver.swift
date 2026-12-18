import AppKit
import ApplicationServices

/// A browser window of NotchApp's own, in the browser the user already uses (and is signed in to):
/// opened fresh so nothing of theirs is touched, with a tab per site, driven through the browser's
/// own scripting (addresses, tabs, bringing it forward) and read through Accessibility (the page's
/// text and links). Clicks and typing go through `GuideHands`, as Guide's do.
///
/// Chromium browsers (Chrome, Vivaldi, Brave, Edge, Arc, Helium…) and Safari. Nothing needs the
/// browser's "Allow JavaScript from Apple Events": pages are never scripted, only read and clicked.
@MainActor
final class BrowserDriver {
    let bundleID: String
    let name: String
    private let safari: Bool
    private var windowID: Int?
    private(set) var pid: pid_t?

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// A page as read: where it is, its title, and its text, with each link's address after it.
    struct Page: Sendable {
        let url: String
        let title: String
        let text: String

        /// Anything a site puts up to stop robots: theirs to deal with, never Guide's.
        var isWall: Bool {
            let t = text.lowercased()
            return ["captcha", "verify you are human", "are you a human", "access denied", "unusual traffic", "press & hold",
                    "please verify you are a human", "checking your browser"].contains { t.contains($0) } && text.count < 6000
        }
    }

    private static let safariIDs: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]
    private static let chromiumIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.vivaldi.Vivaldi", "com.brave.Browser",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "company.thebrowser.dia", "com.operasoftware.Opera",
        "net.imput.helium", "org.chromium.Chromium",
    ]

    /// The default browser, if it's one that can be driven.
    init() throws {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!),
              let id = Bundle(url: app)?.bundleIdentifier else { throw Failure(message: "There's no web browser set as the default.") }
        guard Self.safariIDs.contains(id) || Self.chromiumIDs.contains(id) else {
            throw Failure(message: "\(FileManager.default.displayName(atPath: app.path)) can't be driven. Make Safari or a Chrome-based browser your default.")
        }
        bundleID = id
        safari = Self.safariIDs.contains(id)
        name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: The window

    /// Opens the window with a tab for each address. Launches the browser if it isn't running.
    func open(_ urls: [String]) async throws {
        guard let first = urls.first else { return }
        let rest = urls.dropFirst().map { "make new tab at end of tabs of w with properties {URL:\(Self.quote($0))}" }
        let script = safari ? """
            make new document with properties {URL:\(Self.quote(first))}
            set w to front window
            \(rest.joined(separator: "\n"))
            return id of w
            """ : """
            set w to make new window
            set URL of active tab of w to \(Self.quote(first))
            \(rest.joined(separator: "\n"))
            return id of w
            """
        let out = try await tell(script, timeout: 20)
        guard let id = Int(out) else { throw Failure(message: "\(name) didn't open a window.") }
        windowID = id
        pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
        if let pid { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue) }
    }

    var isOpen: Bool { windowID != nil }

    /// Still there (they may have closed it).
    func exists() async -> Bool {
        guard let w = windowID else { return false }
        return (try? await tell("return exists window id \(w)")) == "true"
    }

    /// Loads `url` in tab `tab` (from 1).
    func go(_ url: String, tab: Int = 1) async throws {
        let w = try window()
        let tabRef = "tab \(tab) of window id \(w)"
        _ = try await tell(safari ? "set URL of \(tabRef) to \(Self.quote(url))" : "set URL of \(tabRef) to \(Self.quote(url))")
    }

    /// Makes tab `tab` the one shown (Accessibility reads only the shown tab).
    func show(tab: Int) async throws {
        let w = try window()
        _ = try await tell(safari ? "set current tab of window id \(w) to tab \(tab) of window id \(w)"
                                  : "set active tab index of window id \(w) to \(tab)")
    }

    /// Opens another tab, shown.
    func newTab(_ url: String) async throws -> Int {
        let w = try window()
        let out = try await tell("""
            make new tab at end of tabs of window id \(w) with properties {URL:\(Self.quote(url))}
            return count of tabs of window id \(w)
            """)
        let n = Int(out) ?? 1
        try await show(tab: n)
        return n
    }

    /// The window in front of everything, for clicks and typing to land in it.
    func front() async {
        guard let w = windowID else { return }
        _ = try? await tell(safari ? "set index of window id \(w) to 1\nactivate" : "set index of window id \(w) to 1\nactivate")
        try? await Task.sleep(for: .milliseconds(350))
    }

    /// Waits for tab `tab` to finish loading (Chromium says; Safari's text is watched until it
    /// settles), then a moment more for pages that fill themselves in.
    func waitLoaded(tab: Int = 1, timeout: TimeInterval = 25) async {
        let until = Date().addingTimeInterval(timeout)
        if !safari, let w = windowID {
            while Date() < until, !Task.isCancelled {
                if (try? await tell("return loading of tab \(tab) of window id \(w)")) == "false" { break }
                try? await Task.sleep(for: .milliseconds(400))
            }
            try? await Task.sleep(for: .milliseconds(900))
            return
        }
        var last = -1
        while Date() < until, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(900))
            let n = (await read())?.text.count ?? 0
            if n > 400, n == last { return }
            last = n
        }
    }

    /// The shown tab's page.
    func read(limit: Int = 24_000) async -> Page? {
        guard let pid, let w = windowID else { return nil }
        // Its title, address and place in the stack: windows from an earlier run can show the same page title.
        let tab = safari ? "current tab of window id \(w)" : "active tab of window id \(w)"
        let info = ((try? await tell("return (\(safari ? "name" : "title") of \(tab)) & linefeed & (URL of \(tab)) & linefeed & (index of window id \(w))")) ?? "")
            .components(separatedBy: "\n")
        let title = info.first ?? "", url = info.count > 1 ? info[1] : "", index = info.count > 2 ? Int(info[2]) ?? 0 : 0
        let page = await Task.detached(priority: .userInitiated) { Self.readPage(pid: pid, title: title, url: url, index: index, limit: limit) }.value
        if page == nil { DebugHooks.log("Browser: nothing read (window \(w) #\(index), “\(title.prefix(40))”, \(url.prefix(60)))") }
        return page
    }

    func close() async {
        guard let w = windowID else { return }
        _ = try? await tell("close window id \(w)")
        windowID = nil
    }

    // MARK: Accessibility

    nonisolated private static func readPage(pid: pid_t, title: String, url tabURL: String, index: Int, limit: Int) -> Page? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let windows: [AXUIElement] = AXReader.value(app, kAXWindowsAttribute) ?? []
        // The windows showing this tab's title (their titles start with it).
        let titled = title.isEmpty ? [] : windows.filter { ((AXReader.value($0, kAXTitleAttribute) as String?) ?? "").hasPrefix(title.prefix(40)) }
        // Of those, the one at the window's place in the stack (both list front to back), else the one on its address.
        var found: (page: AXUIElement, url: String)?
        if index >= 1, index <= windows.count, titled.contains(where: { CFEqual($0, windows[index - 1]) }) {
            found = webArea(in: windows[index - 1])
        }
        if found == nil, titled.count > 1 {
            found = titled.lazy.compactMap { webArea(in: $0) }.first { $0.url == tabURL }
        }
        if found == nil, let window = titled.first ?? AXReader.value(app, kAXMainWindowAttribute) { found = webArea(in: window) }
        guard let (page, url) = found else { return nil }
        return Page(url: url, title: title, text: text(of: page, limit: limit))
    }

    /// The page in the front window of a browser (any app showing a web page), as text, or nil when
    /// it shows none. For Guide's READ: the whole page, also what's scrolled out of view.
    nonisolated static func frontPageText(pid: pid_t, limit: Int) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetMessagingTimeout(app, 1.0)
        guard let window: AXUIElement = AXReader.value(app, kAXFocusedWindowAttribute) ?? AXReader.value(app, kAXMainWindowAttribute),
              let (page, url) = webArea(in: window) else { return nil }
        let title: String = AXReader.value(page, kAXTitleAttribute) ?? ""
        return "Address: \(url)\(title.isEmpty ? "" : "\nTitle: \(title)")\n" + text(of: page, limit: limit)
    }

    /// A web area's text: headings, text, buttons as [label], fields as [field value], links as "text <address>".
    nonisolated private static func text(of page: AXUIElement, limit: Int) -> String {
        var nodes = 0
        var lines: [String] = []
        var chars = 0
        let deadline = Date().addingTimeInterval(4)
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 80, nodes < 12_000, chars < limit, Date() < deadline else { return }
            nodes += 1
            let role: String = AXReader.value(e, kAXRoleAttribute) ?? ""
            if role == "AXLink" {
                let label = Self.label(e)
                if let u: URL = AXReader.value(e, "AXURL"), !label.isEmpty, u.scheme?.hasPrefix("http") == true {
                    let line = "\(label) <\(u.absoluteString)>"
                    lines.append(line)
                    chars += line.count
                    return
                }
            }
            if ["AXStaticText", "AXHeading", "AXButton", "AXTextField", "AXPopUpButton", "AXCell"].contains(role) {
                let t = Self.label(e)
                if !t.isEmpty, lines.last != t {
                    let line = role == "AXButton" ? "[\(t)]" : role == "AXTextField" ? "[field \(t)]" : t
                    lines.append(line)
                    chars += line.count
                }
                if role != "AXCell", role != "AXHeading" { return }
            }
            for c in (AXReader.value(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { walk(c, depth + 1) }
        }
        walk(page, 0)
        return lines.joined(separator: "\n")
    }

    /// A window's page: the web area with a web address (Vivaldi's own controls are a web page too).
    nonisolated private static func webArea(in window: AXUIElement) -> (AXUIElement, String)? {
        var found: (AXUIElement, String)?
        var nodes = 0
        func look(_ e: AXUIElement, _ depth: Int) {
            guard found == nil, depth < 40, nodes < 4000 else { return }
            nodes += 1
            if (AXReader.value(e, kAXRoleAttribute) as String?) == "AXWebArea", let u: URL = AXReader.value(e, "AXURL"),
               ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
                found = (e, u.absoluteString)
                return
            }
            for c in (AXReader.value(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { look(c, depth + 1) }
        }
        look(window, 0)
        return found
    }

    nonisolated private static func label(_ e: AXUIElement) -> String {
        let candidates: [String?] = [AXReader.value(e, kAXValueAttribute), AXReader.value(e, kAXTitleAttribute), AXReader.value(e, kAXDescriptionAttribute)]
        let t = candidates.compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        return String(t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces).prefix(200))
    }

    // MARK: Scripting

    private func window() throws -> Int {
        guard let windowID else { throw Failure(message: "The \(name) window is gone.") }
        return windowID
    }

    /// Runs lines in a `tell` to the browser. Only addresses go in from outside, quoted.
    private func tell(_ body: String, timeout: TimeInterval = 8) async throws -> String {
        let script = """
        with timeout of \(Int(timeout)) seconds
            tell application id "\(bundleID)"
                \(body)
            end tell
        end timeout
        """
        let result = await Shell.runWithError("/usr/bin/osascript", ["-e", script], timeout: timeout + 2)
        if result.code != 0 {
            if result.err.contains("-1743") {
                throw Failure(message: "NotchApp isn't allowed to control \(name). Turn it on in System Settings › Privacy & Security › Automation › NotchApp.")
            }
            DebugHooks.log("BrowserDriver: \(result.err.prefix(200))")
            throw Failure(message: "\(name) didn't do that: \(result.err.prefix(120))")
        }
        return result.out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An AppleScript string. Addresses only: quotes and backslashes escaped, line breaks dropped.
    nonisolated static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "") + "\""
    }
}
