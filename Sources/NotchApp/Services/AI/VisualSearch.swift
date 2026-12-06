import CryptoKit
import CoreML
import Foundation

/// The optional MobileCLIP download that lets picture search understand descriptions
/// ("lighthouse at dusk") rather than only Vision's fixed labels. Downloaded once (~110 MB) from
/// Apple's Core ML release on Hugging Face, compiled on this Mac and kept in Application Support.
@MainActor
final class VisualSearch: ObservableObject {
    static let shared = VisualSearch()

    enum State: Equatable {
        case notInstalled
        case downloading(Double)
        case preparing
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .notInstalled

    /// The model, for the indexer and search on any thread. Each half loads on its first use
    /// (`CLIPModel`) and the whole is let go after a couple of idle minutes: both encoders plus the
    /// tokenizer's tables are well over 100 MB, and kept for good they were the biggest part of the
    /// app's memory. Nil when it isn't installed. The first embed after a while blocks while its
    /// half loads (well under a second).
    nonisolated static var model: CLIPModel? {
        lock.withLock {
            guard usable else { return nil }
            if loaded == nil {
                do {
                    loaded = try CLIPModel(directory: directory)
                } catch {
                    DebugHooks.log("VisualSearch load failed: \(error)")
                    // Damaged or from an incompatible macOS: say so in Settings, and stop trying.
                    usable = false
                    Task { @MainActor in VisualSearch.shared.finishLoading(.failure(error)) }
                }
            }
            lastUse = Date()
            if loaded != nil, !unloadScheduled { scheduleUnload() }
            return loaded
        }
    }

    /// A half of the model wouldn't load (damaged, or from an incompatible macOS): say so in
    /// Settings, and stop trying. Any thread.
    nonisolated static func loadFailed(_ error: Error) {
        lock.withLock {
            usable = false
            loaded = nil
        }
        Task { @MainActor in VisualSearch.shared.finishLoading(.failure(error)) }
    }

    /// Whether the model is installed and loads (no loading involved). Set on the main actor.
    nonisolated static var isUsable: Bool { lock.withLock { usable } }

    /// Loads the model ahead of a search that may need it, off the main thread.
    /// Never waits: it's called as you type, and the lock is held for the whole load, so waiting
    /// on it stalled a keystroke by most of a frame's worth of loading (80 ms and more). A busy lock
    /// means the model is being loaded or used already.
    nonisolated static func prewarm() {
        guard lock.try() else { return }
        let needed = usable && !(loaded?.isTextReady ?? false)
        lock.unlock()
        guard needed else { return }
        // A search embeds words: the text half, not the picture half.
        DispatchQueue.global(qos: .userInitiated).async { model?.prepareText() }
    }

    nonisolated(unsafe) private static var loaded: CLIPModel?
    nonisolated(unsafe) private static var usable = false
    nonisolated(unsafe) private static var lastUse = Date.distantPast
    nonisolated(unsafe) private static var unloadScheduled = false
    private nonisolated static let lock = NSLock()
    private nonisolated static let idleLimit: TimeInterval = 120

    /// Called with the lock held.
    private nonisolated static func scheduleUnload() {
        unloadScheduled = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + idleLimit) {
            lock.withLock {
                unloadScheduled = false
                if Date().timeIntervalSince(lastUse) >= idleLimit {
                    loaded = nil
                } else if loaded != nil {
                    scheduleUnload()
                }
            }
        }
    }

    private var task: Task<Void, Never>?

    nonisolated static let directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NotchApp/MobileCLIP", isDirectory: true)

    // Pinned to fixed commits, and every file checked against its SHA-256 before it's used: a
    // change upstream (or anyone in between) can't swap what NotchApp loads.
    private static let modelBase = "https://huggingface.co/apple/coreml-mobileclip/resolve/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947"
    private static let tokenizerBase = "https://raw.githubusercontent.com/apple/ml-mobileclip/48faa0fea4b08d74188b3841771aca6ff2c92852/ios_app/MobileCLIPExplore/Resources"
    /// Each file with its size (so progress moves smoothly across the whole download) and hash.
    private static let downloads: [(path: String, url: String, bytes: Int64, sha256: String)] = {
        let model: [(String, Int64, String)] = [
            ("mobileclip_s0_image.mlpackage/Manifest.json", 617, "fe07dde983dae92c1799132816ce55f9ff8487f2681b530abf7222025aa27fa4"),
            ("mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/model.mlmodel", 153_260, "2c1afa132c41c6535817cc67894bd7484bc2cbd084ed5e2f12b24f611af17591"),
            ("mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 22_717_696, "87d8f63997bbd2f38ba7defeaaa2c571928bdece56aa9629542198b3ce906ed6"),
            ("mobileclip_s0_text.mlpackage/Manifest.json", 617, "a7cb0864a627468a953afd107262097ad74a0fcf82e49df7e00b9c86385bb7db"),
            ("mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/model.mlmodel", 57_953, "81eba836ff4dbc8ae021d70006288b533ba7eed3c2973d245b0d5ea047305bfd"),
            ("mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 84_871_616, "34723e51445b2630106e94e1fdbebed80e7676b404fb839f4eb9bec97bdcad68"),
        ]
        let tokenizer: [(String, Int64, String)] = [
            ("clip-vocab.json", 1_197_317, "7aeb221a2a93047170070379743b49204c13d6993d9947323cd94b75c1f657ba"),
            ("clip-merges.txt", 3_194_958, "7e0847f6fced8bd28a736dcaeab20e64ac19010771700197ba479a0a8e517d4f"),
        ]
        return model.map { ($0.0, "\(modelBase)/\($0.0)", $0.1, $0.2) } + tokenizer.map { ($0.0, "\(tokenizerBase)/\($0.0)", $0.1, $0.2) }
    }()

    enum DownloadError: LocalizedError {
        case corrupt(String)
        var errorDescription: String? {
            switch self {
            case .corrupt(let name): "The download of \(name) didn't match what was expected. Try again."
            }
        }
    }

    nonisolated static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var isInstalled: Bool { CLIPModel.files.allSatisfy { FileManager.default.fileExists(atPath: Self.directory.appendingPathComponent($0).path) } }

    /// Checks the model downloaded before still loads (then lets it go until a search needs it).
    /// At launch: an installed model counts as ready without loading it (both encoders are over
    /// 100 MB, and loading them only to let go was most of the app's launch-time memory peak). The
    /// first search loads it; one that won't load then is reported (`model`).
    func start() {
        guard isInstalled else { return }
        Self.lock.withLock { Self.usable = true }
        state = .ready
    }

    func install() {
        guard task == nil, state != .ready else { return }
        state = .downloading(0)
        task = Task {
            do {
                try await download()
                state = .preparing
                try await compile()
                _ = try await Task.detached(priority: .utility) { try CLIPModel(directory: Self.directory, eager: true) }.value
                finishLoading(.success(()))
            } catch {
                state = Task.isCancelled ? .notInstalled : .failed(error.localizedDescription)
            }
            task = nil
        }
    }

    func cancel() {
        task?.cancel()
    }

    func remove() {
        task?.cancel()
        Self.lock.withLock { Self.loaded = nil; Self.usable = false }
        try? FileManager.default.removeItem(at: Self.directory)
        ImageIndexStore.shared.removeVectors()
        state = .notInstalled
    }

    private func finishLoading(_ result: Result<Void, Error>) {
        switch result {
        case .success:
            Self.lock.withLock { Self.usable = true }
            state = .ready
            // Pictures indexed before the model was here get their vectors on the next pass.
            ImageIndex.shared.refresh()
        case .failure(let error):
            DebugHooks.log("VisualSearch load failed: \(error)")
            state = .failed("Couldn't load the model. Remove it and download again.")
        }
    }

    // MARK: - Install

    private var staging: URL { Self.directory.deletingLastPathComponent().appendingPathComponent("MobileCLIP-download", isDirectory: true) }

    private func download() async throws {
        let fm = FileManager.default
        try? fm.removeItem(at: staging)
        let total = Self.downloads.reduce(0) { $0 + $1.bytes }
        var done: Int64 = 0
        for file in Self.downloads {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(file.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = done
            try await Self.fetch(URL(string: file.url)!, to: target) { [weak self] fraction in
                Task { @MainActor in self?.state = .downloading(Double(base + Int64(Double(file.bytes) * fraction)) / Double(total)) }
            }
            let hash = await Task.detached(priority: .utility) { Self.sha256(of: target) }.value
            guard hash == file.sha256 else {
                try? fm.removeItem(at: staging)
                throw DownloadError.corrupt((file.path as NSString).lastPathComponent)
            }
            done += file.bytes
        }
    }

    /// Compiles both packages for this Mac and moves everything into place.
    private func compile() async throws {
        let fm = FileManager.default
        let staging = staging
        try fm.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        for name in ["mobileclip_s0_image", "mobileclip_s0_text"] {
            let compiled = try await MLModel.compileModel(at: staging.appendingPathComponent("\(name).mlpackage"))
            let target = Self.directory.appendingPathComponent("\(name).mlmodelc")
            try? fm.removeItem(at: target)
            try fm.moveItem(at: compiled, to: target)
        }
        for name in ["clip-vocab.json", "clip-merges.txt"] {
            let target = Self.directory.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: staging.appendingPathComponent(name), to: target)
        }
        try? fm.removeItem(at: staging)
    }

    /// Downloads one file, reporting how much of it has arrived.
    private nonisolated static func fetch(_ url: URL, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let box = TaskBox()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let task = URLSession.shared.downloadTask(with: url) { temp, response, error in
                    if let error { return continuation.resume(throwing: error) }
                    guard let temp, (response as? HTTPURLResponse)?.statusCode == 200 else {
                        return continuation.resume(throwing: URLError(.badServerResponse))
                    }
                    do {
                        try? FileManager.default.removeItem(at: target)
                        try FileManager.default.moveItem(at: temp, to: target)
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                box.observation = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
                box.task = task
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
        }
    }

    private final class TaskBox: @unchecked Sendable {
        var task: URLSessionDownloadTask?
        var observation: NSKeyValueObservation?
    }
}
