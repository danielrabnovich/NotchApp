import AppKit
import NotchKit
import Security

/// Keeps NotchApp itself up to date from the GitHub repo's releases: checks the latest one (daily,
/// and from Settings → About), offers it in the notch, then downloads its zip, checks it's
/// NotchApp and properly signed, swaps it in and relaunches. The repo is public, so nothing signs in.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    static let repo = (Bundle.main.object(forInfoDictionaryKey: "NotchAppReleasesRepo") as? String) ?? "danielrabnovich/NotchApp"

    struct Release: Equatable {
        let version: String
        let notes: String
        let assetID: Int
        let assetName: String
        let page: URL?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case installing(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?
    private var timer: Timer?

    /// The full version, beta suffix included ("1.13.0-beta.2"); CFBundleShortVersionString holds numbers only.
    nonisolated static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "NotchAppVersion") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
    }

    func start() {
        Self.forgetSavedToken()
        // A while after launch, then daily; the notch says so only for a version not yet offered.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.check(quietly: true) }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated { AppUpdater.shared.check(quietly: true) }
        }
        timer?.tolerance = 60
    }

    /// Builds from when the repo was private kept a GitHub token in the Keychain; it isn't needed
    /// any more, so it doesn't stay behind.
    private static func forgetSavedToken() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.notchapp.NotchApp",
                                    kSecAttrAccount as String: "github-token"]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Checking

    /// Prereleases are offered too (Settings → About → Get beta updates).
    static var wantsBetas: Bool { UserDefaults.standard.bool(forKey: "betaUpdates") }

    func check(quietly: Bool = false) {
        guard state != .checking, !isInstalling else { return }
        if !quietly { state = .checking }
        Task {
            do {
                let release = try await Self.latest(includingBetas: Self.wantsBetas)
                lastChecked = Date()
                guard let release, Self.isNewer(release.version, than: Self.currentVersion) else {
                    if !quietly { state = .upToDate }
                    return
                }
                // A version this Mac can't run (it needs a newer macOS, found when it was downloaded) isn't offered again.
                if UserDefaults.standard.string(forKey: "updateUnsupported") == release.version {
                    if !quietly { state = .failed("NotchApp \(release.version) needs a newer version of macOS.") }
                    return
                }
                state = .available(release)
                let offered = UserDefaults.standard.string(forKey: "updateOffered")
                if !quietly || offered != release.version {
                    UserDefaults.standard.set(release.version, forKey: "updateOffered")
                    NotchPresenter.shared.offer(Prompt(icon: "arrow.down.app.fill", tint: .systemBlue,
                                                       title: "NotchApp \(release.version) is ready",
                                                       detail: release.notes.split(separator: "\n").first.map(String.init) ?? "Install it now; NotchApp restarts by itself.",
                                                       actions: [.init(title: "Install & Restart", primary: true) { AppUpdater.shared.install() },
                                                                 .init(title: "Later") {}]),
                                                peek: quietly)
                }
            } catch {
                if !quietly { state = .failed(error.localizedDescription) }
            }
        }
    }

    private var isInstalling: Bool { if case .installing = state { true } else { false } }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func request(_ url: URL, accept: String = "application/vnd.github+json") async throws -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("NotchApp/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// The newest published release with a NotchApp zip, or nil when there's none yet. Betas come
    /// from the release list (GitHub's "latest" never points at a prerelease).
    private static func latest(includingBetas: Bool) async throws -> Release? {
        let path = includingBetas ? "releases?per_page=20" : "releases/latest"
        let url = URL(string: "https://api.github.com/repos/\(repo)/\(path)")!
        let (data, response) = try await URLSession.shared.data(for: try await request(url))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // No release published yet.
        if status == 404 { return nil }
        // Without signing in, GitHub allows 60 requests an hour from one address.
        if status == 403 || status == 429 { throw Failure(message: "GitHub is busy right now. Try again in a little while.") }
        guard status == 200, let json = try? JSONSerialization.jsonObject(with: data) else {
            throw Failure(message: "GitHub didn't answer (\(status)).")
        }
        let objects: [[String: Any]] = (json as? [[String: Any]]) ?? ((json as? [String: Any]).map { [$0] } ?? [])
        return objects.compactMap(release(from:))
            .filter { includingBetas || ReleaseVersion($0.version)?.isPrerelease == false }
            .max { (ReleaseVersion($0.version) ?? ReleaseVersion("0")!) < (ReleaseVersion($1.version) ?? ReleaseVersion("0")!) }
    }

    private static func release(from obj: [String: Any]) -> Release? {
        guard obj["draft"] as? Bool != true else { return nil }
        let tag = (obj["tag_name"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard ReleaseVersion(tag) != nil else { return nil }
        let assets = obj["assets"] as? [[String: Any]] ?? []
        guard let zip = assets.first(where: { ($0["name"] as? String ?? "").hasSuffix(".zip") }),
              let id = zip["id"] as? Int else { return nil }
        return Release(version: tag, notes: obj["body"] as? String ?? "", assetID: id, assetName: zip["name"] as? String ?? "NotchApp.zip",
                       page: (obj["html_url"] as? String).flatMap(URL.init(string:)))
    }

    /// "1.10.0" is newer than "1.9.2"; "1.13.0" is newer than "1.13.0-beta.3".
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        guard let x = ReleaseVersion(a) else { return false }
        guard let y = ReleaseVersion(b) else { return true }
        return y < x
    }

    // MARK: - Installing

    func install() {
        guard case .available(let release) = state else { return }
        // A copy run from a disk image or a translocated download can't be replaced in place.
        guard !AppLocation.isReadOnly else {
            state = .failed("Move NotchApp to your Applications folder first, then update.")
            AppLocation.offerMove(force: true)
            return
        }
        state = .installing("Downloading \(release.version)…")
        Task {
            do {
                let app = try await Self.download(release)
                state = .installing("Checking it…")
                try await Self.verify(app, version: release.version)
                state = .installing("Restarting…")
                Tips.rememberRelease(version: release.version, notes: release.notes, page: release.page)
                try Self.swap(in: app)
            } catch {
                state = .failed(error.localizedDescription)
                Self.removeDownloads()
                ActivityCenter.shared.show(.notice(title: "Update didn't install", detail: error.localizedDescription,
                                                   icon: "exclamationmark.triangle.fill", tone: .warning), for: 5)
            }
        }
    }

    /// The release's zip, unpacked; returns the NotchApp.app inside.
    private static func download(_ release: Release) async throws -> URL {
        let url = URL(string: "https://api.github.com/repos/\(repo)/releases/assets/\(release.assetID)")!
        let (file, response) = try await URLSession.shared.download(for: try await request(url, accept: "application/octet-stream"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(message: "The download didn't come through.") }
        removeDownloads()
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("NotchAppUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        // A fixed name: the asset's own name comes from the server and could hold "../".
        let zip = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: file, to: zip)
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        let unzip = await Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path], timeout: 120)
        guard unzip.ok, let app = (try FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: [.isSymbolicLinkKey]))
            .first(where: { $0.pathExtension == "app" }) else { throw Failure(message: "The download wasn't an app.") }
        // A real folder inside the download, not a link pointing somewhere else.
        guard (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
              app.resolvingSymlinksInPath().path.hasPrefix(unpacked.resolvingSymlinksInPath().path + "/") else {
            throw Failure(message: "The download wasn't an app.")
        }
        return app
    }

    /// Earlier downloads (a failed or interrupted update) don't pile up in the temporary folder.
    private static func removeDownloads() {
        let temp = FileManager.default.temporaryDirectory
        for item in (try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []
        where item.lastPathComponent.hasPrefix("NotchAppUpdate-") {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// The same app (bundle ID), one this Mac can run, signed by the same developer as the running
    /// copy (or one it names as its successor), and, for a Developer ID copy, notarized by Apple.
    private static func verify(_ app: URL, version: String) async throws {
        guard let bundle = Bundle(url: app), bundle.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw Failure(message: "The download isn't NotchApp.")
        }
        // Checked before anything is swapped: once the old copy is in the Trash, an app that won't
        // start here would leave no NotchApp at all.
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let minimum = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String
        guard ReleaseVersion.system((os.majorVersion, os.minorVersion, os.patchVersion), satisfies: minimum) else {
            await MainActor.run { UserDefaults.standard.set(version, forKey: "updateUnsupported") }
            throw Failure(message: "NotchApp \(version) needs macOS \(minimum ?? "") or later.")
        }
        guard let archs = bundle.executableArchitectures?.map(\.intValue), archs.contains(Self.runningArchitecture) else {
            throw Failure(message: "NotchApp \(version) doesn't run on this Mac's processor.")
        }
        guard await Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], timeout: 60).ok else {
            throw Failure(message: "The download's signature doesn't check out.")
        }
        // Both must carry a developer's team. A copy without one (an ad-hoc build) can't tell a
        // genuine update from any app with the same bundle ID, so it doesn't install updates itself.
        guard let mine = teamIdentifier(Bundle.main.bundleURL) else {
            throw Failure(message: "This copy isn't signed by a developer, so it can't check updates are genuine. Download the update from the release page instead.")
        }
        guard let theirs = teamIdentifier(app), trustedTeams(mine).contains(theirs) else {
            throw Failure(message: "The download is signed by someone else.")
        }
        // A Developer ID copy only takes notarized updates: what Gatekeeper would ask of a download.
        // (The updater's own download isn't quarantined, so Gatekeeper wouldn't look by itself.)
        if isDeveloperID(Bundle.main.bundleURL) {
            guard await Shell.run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path], timeout: 60).ok else {
                throw Failure(message: "The download isn't notarized by Apple.")
            }
        }
    }

    /// The running copy's own team, plus any it was built to trust (`NotchAppTrustedTeams`, set by
    /// build.sh's TRUSTED_TEAMS): how a release moves its users to a new signing team.
    nonisolated static func trustedTeams(_ mine: String) -> Set<String> {
        let extra = (Bundle.main.object(forInfoDictionaryKey: "NotchAppTrustedTeams") as? [String]) ?? []
        return Set([mine] + extra.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    nonisolated static var runningArchitecture: Int {
        #if arch(arm64)
        NSBundleExecutableArchitectureARM64
        #else
        NSBundleExecutableArchitectureX86_64
        #endif
    }

    /// Signed with a Developer ID Application certificate (what copies outside the App Store carry).
    nonisolated static func isDeveloperID(_ app: URL) -> Bool {
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13]" as CFString,
                                             [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// The signing team of an app, read with the Security framework (no shell, so no path can
    /// become a command); nil when it has none (ad-hoc signed) or the signature doesn't hold.
    nonisolated static func teamIdentifier(_ app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let team = dict[kSecCodeInfoTeamIdentifier as String] as? String,
              !team.isEmpty else { return nil }
        return team
    }

    /// The old copy goes to the Trash, the new one takes its place, and it starts once this one has quit.
    private static func swap(in app: URL) throws {
        let current = Bundle.main.bundleURL
        var trashed: NSURL?
        try FileManager.default.trashItem(at: current, resultingItemURL: &trashed)
        do {
            try FileManager.default.moveItem(at: app, to: current)
        } catch {
            if let trashed = trashed as URL? { try? FileManager.default.moveItem(at: trashed, to: current) }
            throw error
        }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The pid and path go in as arguments, never into the script's text.
        relaunch.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; /usr/bin/open "$2""#,
                              "sh", String(getpid()), current.path]
        try relaunch.run()
        NSApp.terminate(nil)
    }
}
