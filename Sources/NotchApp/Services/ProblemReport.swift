import AppKit

/// Settings → About → Report a Problem, and a crash Prompt's Report button: opens a new GitHub
/// issue filled in with what helps (version, macOS, Mac model, the crash summary) and nothing
/// personal. The person reads it and decides whether to send it; nothing goes anywhere by itself.
@MainActor
enum ProblemReport {
    static let issuesURL = URL(string: "https://github.com/\(AppUpdater.repo)/issues/new")!
    static let privacyURL = URL(string: "https://github.com/\(AppUpdater.repo)/blob/main/PRIVACY.md")!

    /// "MacBookPro18,3"
    static var model: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &bytes, &size, nil, 0)
        return String(cString: bytes)
    }

    static var environment: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return """
        - NotchApp \(AppUpdater.currentVersion) (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))
        - macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
        - \(model), \(NSScreen.screens.count) display\(NSScreen.screens.count == 1 ? "" : "s")\(NSScreen.screens.contains(where: \.hasNotch) ? ", notch" : "")
        """
    }

    static func open(crash: CrashReports.Report? = nil) {
        var body = "**What happened?**\n\n\n**What did you expect?**\n\n\n**Steps to reproduce**\n1. \n\n**Environment**\n\(environment)\n"
        var title = ""
        if let crash {
            title = "Crash: "
            // The crash summary names NotchApp's own code only; frames are capped to stay inside a URL.
            let summary = CrashReports.summary(crash).split(separator: "\n").prefix(40).joined(separator: "\n")
            body += "\n**Crash summary**\n```\n\(summary)\n```\n"
        }
        var components = URLComponents(url: issuesURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: body)]
        // GitHub (and browsers) cut very long addresses: past ~7,000 characters the summary is copied instead.
        if let url = components.url, url.absoluteString.count < 7000 {
            NSWorkspace.shared.open(url)
        } else {
            if let crash { CrashReports.copySummary(crash) }
            components.queryItems = [URLQueryItem(name: "title", value: title),
                                     URLQueryItem(name: "body", value: "**What happened?**\n\n\n**Environment**\n\(environment)\n\n**Crash summary**\n(pasted from the clipboard)\n")]
            if let url = components.url { NSWorkspace.shared.open(url) }
        }
    }
}
