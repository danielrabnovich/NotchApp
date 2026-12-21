import AppKit
import Foundation

/// Runs a model downloaded with Unsloth on this Mac: Unsloth's own llama.cpp build (or Homebrew's)
/// serves a GGUF at http://127.0.0.1:8091/v1, and NotchApp talks to it as an OpenAI-compatible
/// server (the "Other (OpenAI-compatible)" provider, pointed here). NotchApp starts it when a request
/// needs it, and stops it after `idleSeconds` unused (and when NotchApp quits): loaded, the model holds
/// a couple of GB, and it loads again in a second or two.
///
/// Settings › Models › Unsloth walks through it (UnslothSetup).
@MainActor
final class UnslothServer: ObservableObject {
    static let shared = UnslothServer()

    /// 8091 (another only for the live test, so it doesn't meet the installed copy's server).
    nonisolated static var port: Int {
        let set = UserDefaults.standard.integer(forKey: "unslothPort")
        return set > 0 ? set : 8091
    }
    nonisolated static var baseURL: String { "http://127.0.0.1:\(port)/v1" }

    enum State: Equatable {
        case stopped
        /// Loading the model (or downloading it first, for a Hugging Face name).
        case starting(downloading: Bool)
        case running
        case failed(String)
    }

    /// A GGUF on disk.
    struct Model: Identifiable, Hashable {
        let path: String
        /// "unsloth/gemma-4-12b-it-GGUF", when it came from Hugging Face.
        let repo: String?
        let file: String
        let bytes: Int64
        var id: String { path }
        /// "gemma-4-12b-it · Q4_K_S"
        var title: String {
            let stem = (file as NSString).deletingPathExtension
            guard let quant = UnslothServer.quant(in: stem) else { return stem }
            let name = stem.replacingOccurrences(of: "-" + quant, with: "").replacingOccurrences(of: "." + quant, with: "")
            return "\(name) · \(quant)"
        }
        /// The name the server answers to ("gemma-4-12b-it").
        var alias: String { UnslothServer.alias(for: (file as NSString).deletingPathExtension) }
        var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        /// Roughly what it needs in memory: the weights plus room for its context.
        var fits: Bool { Double(bytes) + 2e9 < Double(ProcessInfo.processInfo.physicalMemory) * 0.7 }
    }

    @Published private(set) var state: State = .stopped
    @Published private(set) var models: [Model] = []
    @Published var serverPath: String?
    /// The model running, or the one being started.
    @Published private(set) var current: String?
    /// The last line the server printed, while it starts (download progress, loading).
    @Published private(set) var lastLine = ""

    private var process: Process?
    private var health: Task<Void, Never>?

    static let modelKey = "unslothModel"
    /// What to run: a GGUF's path, or a Hugging Face name ("unsloth/gemma-4-12b-it-GGUF:Q4_K_S").
    var chosen: String {
        get { UserDefaults.standard.string(forKey: Self.modelKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: Self.modelKey); objectWillChange.send() }
    }

    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/NotchApp/unsloth-server.log")

    // MARK: Finding things

    /// Unsloth installs llama.cpp in ~/.unsloth; Homebrew's works too.
    nonisolated static func findServer() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.unsloth/llama.cpp/build/bin/llama-server",
                "/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    nonisolated static var unslothInstalled: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.isExecutableFile(atPath: "\(home)/.local/bin/unsloth")
            || FileManager.default.fileExists(atPath: "\(home)/.unsloth/studio")
    }

    /// GGUFs Unsloth (and llama.cpp) downloaded: Hugging Face's cache and llama.cpp's own. Vision
    /// projectors and speculative-decoding drafts are left out: they aren't models to chat with.
    nonisolated static func findModels() -> [Model] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var out: [Model] = []
        let hub = home.appendingPathComponent(".cache/huggingface/hub")
        for repoDir in (try? fm.contentsOfDirectory(atPath: hub.path)) ?? [] where repoDir.hasPrefix("models--") {
            let repo = repoDir.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
            let snapshots = hub.appendingPathComponent(repoDir).appendingPathComponent("snapshots")
            for snap in (try? fm.contentsOfDirectory(atPath: snapshots.path)) ?? [] {
                let dir = snapshots.appendingPathComponent(snap)
                for file in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where usable(file) {
                    let path = dir.appendingPathComponent(file).path
                    out.append(Model(path: path, repo: repo, file: file, bytes: size(path)))
                }
            }
        }
        let llamaCache = home.appendingPathComponent("Library/Caches/llama.cpp")
        for file in (try? fm.contentsOfDirectory(atPath: llamaCache.path)) ?? [] where usable(file) {
            let path = llamaCache.appendingPathComponent(file).path
            out.append(Model(path: path, repo: nil, file: file, bytes: size(path)))
        }
        // Only the first part of a split model ("-00001-of-00003") is loaded.
        return out.filter { !$0.file.contains("-of-") || $0.file.contains("-00001-of-") }
            .sorted { ($0.repo?.hasPrefix("unsloth/") ?? false ? 0 : 1, $0.file) < ($1.repo?.hasPrefix("unsloth/") ?? false ? 0 : 1, $1.file) }
    }

    nonisolated private static func usable(_ file: String) -> Bool {
        let f = file.lowercased()
        return f.hasSuffix(".gguf") && !f.hasPrefix("mmproj") && !f.hasPrefix("mtp-") && !f.contains("draft")
    }

    nonisolated private static func size(_ path: String) -> Int64 {
        // Hugging Face's cache keeps symlinks to blobs: the size is the blob's.
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return ((try? FileManager.default.attributesOfItem(atPath: resolved))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    nonisolated static func quant(in stem: String) -> String? {
        let pattern = #"(UD-)?(I?Q\d(_[A-Z0-9]+)*|F16|BF16|F32|MXFP4)"#
        guard let r = stem.range(of: pattern, options: [.regularExpression, .caseInsensitive, .backwards]) else { return nil }
        return String(stem[r])
    }

    nonisolated static func alias(for stem: String) -> String {
        var name = stem
        if let q = quant(in: stem) { name = name.replacingOccurrences(of: "-" + q, with: "").replacingOccurrences(of: "." + q, with: "") }
        if let r = name.range(of: #"-\d{5}-of-\d{5}$"#, options: .regularExpression) { name.removeSubrange(r) }
        return name.lowercased()
    }

    /// "unsloth/gemma-4-12b-it-GGUF:Q4_K_S" or a bare repo.
    nonisolated static func isHuggingFaceName(_ s: String) -> Bool {
        s.range(of: #"^[\w.-]+/[\w.-]+(:[\w.-]+)?$"#, options: .regularExpression) != nil
    }

    func refresh() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { (Self.findServer(), Self.findModels()) }.value
            serverPath = found.0
            models = found.1
            if chosen.isEmpty, let first = models.first(where: \.fits) ?? models.first { chosen = first.path }
        }
    }

    /// The name requests use for what's chosen.
    var alias: String {
        if let model = models.first(where: { $0.path == chosen }) { return model.alias }
        if Self.isHuggingFaceName(chosen) {
            let repo = chosen.split(separator: ":").first.map(String.init) ?? chosen
            return Self.alias(for: (repo.split(separator: "/").last.map(String.init) ?? repo).replacingOccurrences(of: "-GGUF", with: "", options: .caseInsensitive))
        }
        return Self.alias(for: ((chosen as NSString).lastPathComponent as NSString).deletingPathExtension)
    }

    // MARK: Running

    /// Whether any feature uses it (the provider pointed at this server).
    var inUse: Bool {
        let s = AppSettings.shared
        guard s.cloudBaseURL(for: .custom) == Self.baseURL else { return false }
        return s.aiProvider == .custom || AITool.allCases.contains { s.route(for: $0).provider == .custom }
    }

    /// Whether a request can bring it up: a model chosen and llama.cpp found.
    var canRun: Bool { !chosen.isEmpty && (serverPath ?? Self.findServer()) != nil }

    /// A request to this server (rather than another one at a local address).
    nonisolated static func serves(_ url: URL) -> Bool { url.absoluteString.hasPrefix(baseURL) }

    // MARK: Started when used, stopped when idle

    /// How long it stays loaded unused. Ten minutes; `defaults write … unslothIdleSeconds` to try it.
    static var idleSeconds: Double {
        let set = UserDefaults.standard.double(forKey: "unslothIdleSeconds")
        return set > 0 ? set : 600
    }
    private var busy = 0
    /// The last one stopped, until it has exited.
    private var stopping: Process?
    private var idle: Task<Void, Never>?

    /// Before a request: true once it's running, starting it first when it isn't. Pair with `end()`.
    func begin() async -> Bool {
        busy += 1
        idle?.cancel()
        if state == .running, process?.isRunning == true { return true }
        // One stopped a moment ago takes a few seconds to let go of the port.
        let left = Self.leftBehind()
        if let left { DebugHooks.log("Unsloth: stopping one left running by an earlier NotchApp (\(left))"); kill(left, SIGTERM) }
        for _ in 0..<50 where stopping?.isRunning == true || left.map({ kill($0, 0) == 0 }) == true {
            try? await Task.sleep(for: .milliseconds(200))
        }
        // Another request may have started it during that wait: starting again would stop it.
        if case .starting = state {} else if state != .running || process?.isRunning != true { start() }
        while case .starting = state {
            // A request stopped or timed out while the model loads: a cancelled sleep returns at once, so
            // waiting on would spin on the main thread. The model goes on loading for the next one.
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return false }
        }
        return state == .running
    }

    /// The server an earlier NotchApp started and never got to stop (it crashed or was force-quit): it
    /// would keep the model in memory and the port taken, so a new one couldn't start. Only ever one
    /// this app noted down itself, still the same program, with nothing left running it.
    static func leftBehind() -> pid_t? {
        guard let noted = UserDefaults.standard.dictionary(forKey: startedKey),
              let pid = (noted["pid"] as? Int).map(pid_t.init), pid > 1, let path = noted["path"] as? String,
              pid != shared.process?.processIdentifier, pid != shared.stopping?.processIdentifier else { return nil }
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0,
              info.pbi_ppid == 1, abs(Double(info.pbi_start_tvsec) - (noted["at"] as? Double ?? 0)) < 5 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let running = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
        return running == URL(fileURLWithPath: path).resolvingSymlinksInPath().path ? pid : nil
    }
    private static let startedKey = "unslothStarted"

    /// At launch: gives back the memory of one left behind, without waiting for the next request.
    func stopLeftBehind() {
        if let pid = Self.leftBehind() { kill(pid, SIGTERM) }
    }

    /// After a request, whether `begin()` worked or not.
    func end() {
        busy = max(0, busy - 1)
        stopWhenIdle()
    }

    /// `begin()` for a request that can't go ahead without it: throws when it didn't start.
    nonisolated static func up() async throws {
        guard await shared.begin() else {
            await shared.end()
            try Task.checkCancellation()
            throw CloudLLM.CloudError(message: "Unsloth's model didn't start. Settings › Models › Unsloth shows why.")
        }
    }

    private func stopWhenIdle() {
        idle?.cancel()
        guard busy == 0, process != nil else { return }
        let wait = Self.idleSeconds
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled, self.busy == 0, self.process != nil else { return }
            DebugHooks.log("Unsloth: stopped after \(Int(wait)) s unused")
            self.stop()
        }
    }

    func start() {
        guard !chosen.isEmpty else { return }
        stop()
        guard let server = serverPath ?? Self.findServer() else {
            state = .failed("Unsloth's llama.cpp isn't installed.")
            return
        }
        let download = !FileManager.default.fileExists(atPath: chosen)
        var args = download ? ["-hf", chosen] : ["-m", chosen]
        // Its vision projector beside it, when there is one, so screen questions can show it the screen.
        if !download, let projector = projector(beside: chosen) { args += ["--mmproj", projector] }
        args += ["--host", "127.0.0.1", "--port", String(Self.port), "-ngl", "99", "-c", "16384",
                 "--jinja", "--alias", alias]
        let p = Process()
        p.executableURL = URL(fileURLWithPath: server)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try? FileManager.default.createDirectory(at: Self.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: Self.logURL.path, contents: nil)
        let log = try? FileHandle(forWritingTo: Self.logURL)
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            try? log?.write(contentsOf: data)
            let text = String(decoding: data, as: UTF8.self)
            let line = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).last.map(String.init) ?? ""
            Task { @MainActor in if !line.isEmpty { self?.lastLine = String(line.suffix(140)) } }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                guard let self, self.process === proc else { return }
                self.process = nil
                self.health?.cancel()
                if case .stopped = self.state { return }
                self.state = .failed("The server stopped (code \(proc.terminationStatus)). \(self.lastLine)")
            }
        }
        do { try p.run() } catch {
            state = .failed("Couldn't start \(server).")
            return
        }
        process = p
        current = chosen
        UserDefaults.standard.set(["pid": Int(p.processIdentifier), "path": server, "at": Date().timeIntervalSince1970], forKey: Self.startedKey)
        state = .starting(downloading: download)
        DebugHooks.log("Unsloth: starting \(alias) from \((chosen as NSString).lastPathComponent)")
        health = Task { [weak self] in
            // Up to 30 minutes for a download, 5 to load.
            let deadline = Date().addingTimeInterval(download ? 1800 : 300)
            while !Task.isCancelled, Date() < deadline {
                if await Self.isHealthy() {
                    self?.state = .running
                    DebugHooks.log("Unsloth: \(self?.alias ?? "") running")
                    self?.stopWhenIdle()
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if !Task.isCancelled { self?.state = .failed("It didn't start in time. See \(Self.logURL.lastPathComponent).") }
        }
    }

    func stop() {
        health?.cancel()
        idle?.cancel()
        state = .stopped
        if let p = process, p.isRunning { p.terminate(); stopping = p }
        process = nil
    }

    /// Points NotchApp at it: for every feature, or for Search only.
    func use(everywhere: Bool) {
        let s = AppSettings.shared
        s.cloudBaseURLs[AIProvider.custom.rawValue] = Self.baseURL
        s.cloudModels[AIProvider.custom.rawValue] = alias
        if everywhere { s.aiProvider = .custom } else { s.setModel(ToolModel(provider: .custom, model: alias), for: .search) }
        objectWillChange.send()
    }

    nonisolated static func isHealthy() async -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!)
        request.timeoutInterval = 2
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return String(decoding: data, as: UTF8.self).contains("ok")
    }

    private func projector(beside path: String) -> String? {
        let dir = (path as NSString).deletingLastPathComponent
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return files.first { $0.lowercased().hasPrefix("mmproj") && $0.lowercased().hasSuffix(".gguf") }
            .map { (dir as NSString).appendingPathComponent($0) }
    }

    /// One question, to show it working: the reply and how long it took.
    func tryIt() async -> (reply: String, seconds: Double)? {
        let started = Date()
        let config = CloudLLM.Config(provider: .custom, key: nil, model: alias, baseURL: URL(string: Self.baseURL)!)
        guard let reply = try? await AITool.$current.withValue(.search, operation: {
            try await CloudLLM.chat(config, system: "Answer in one short sentence.", user: "What is the capital of Australia?",
                                    images: [], json: false, quick: true)
        }) else { return nil }
        return (reply, Date().timeIntervalSince(started))
    }
}
