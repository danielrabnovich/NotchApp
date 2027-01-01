import SwiftUI

/// Settings › Models: a model from Unsloth, running on this Mac. A row while it isn't set up, and
/// once it is, its status and controls.
struct UnslothSection: View {
    @ObservedObject private var server = UnslothServer.shared
    @EnvironmentObject private var s: AppSettings
    @State private var showSetup = false

    var body: some View {
        Section {
            if server.inUse {
                LabeledContent {
                    HStack(spacing: 8) {
                        UnslothStatus(state: server.state)
                        switch server.state {
                        case .running, .starting: Button("Stop") { server.stop() }
                        default: Button("Start") { server.start() }.disabled(server.chosen.isEmpty)
                        }
                    }
                } label: {
                    RowLabel(title: "Unsloth · \(server.alias)",
                             subtitle: "Runs on this Mac while NotchApp is open, and starts with it.")
                }
                LabeledContent {
                    Button("Change…") { showSetup = true }
                } label: {
                    RowLabel(title: "Model and setup", subtitle: "Pick another model, or download one.")
                }
            } else {
                LabeledContent {
                    Button("Set Up…") { showSetup = true }
                } label: {
                    RowLabel(title: "Unsloth", subtitle: "Run a model you downloaded with Unsloth (Gemma, Qwen, Llama…) on this Mac: private, free and fast.", shown: true)
                }
            }
        } header: {
            if server.inUse { Text("Unsloth") }
        }
        .sheet(isPresented: $showSetup) { UnslothSetup().environmentObject(s) }
        .task { server.refresh() }
    }
}

struct UnslothStatus: View {
    let state: UnslothServer.State
    var body: some View {
        switch state {
        case .running: Label("Running", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.good)
        case .starting(let downloading):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(downloading ? "Downloading…" : "Loading…").foregroundStyle(Ink.soft)
            }
        case .stopped: Text(UnslothServer.shared.inUse ? "Not loaded · starts when used" : "Stopped").foregroundStyle(Ink.soft)
        case .failed: Label("Didn't start", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Ink.warn)
        }
    }
}

/// The walkthrough: find Unsloth, pick a model, start it, try it, use it.
struct UnslothSetup: View {
    @ObservedObject private var server = UnslothServer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var download = ""
    @State private var trial: (reply: String, seconds: Double)?
    @State private var trying = false
    @State private var trialFailed = false

    /// A model Unsloth publishes that suits most Macs (about 7 GB).
    static let suggested = "unsloth/gemma-4-12b-it-GGUF:Q4_K_S"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    step(1, "Get Unsloth", done: server.serverPath != nil) { installStep }
                    step(2, "Pick a model", done: !server.chosen.isEmpty) { modelStep }
                    step(3, "Start it and try it", done: server.state == .running && trial != nil) { startStep }
                    step(4, "Use it", done: server.inUse) { useStep }
                }
                .padding(24)
            }
            Divider()
            HStack {
                Text("Nothing leaves this Mac but web searches.").font(.caption).foregroundStyle(Ink.soft)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 640)
        .task { server.refresh() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "cpu").font(.system(size: 22)).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(RoundedRectangle(cornerRadius: 10).fill(.green.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text("Run a model with Unsloth").font(.title3.weight(.semibold))
                Text("Unsloth downloads open models made small enough for a Mac. NotchApp runs one with Unsloth's llama.cpp and uses it like any other model.")
                    .font(.callout).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
    }

    // MARK: Steps

    @ViewBuilder private var installStep: some View {
        if let path = server.serverPath {
            Label(path.contains("/.unsloth/") ? "Unsloth's llama.cpp is installed." : "llama.cpp is installed (\(path)).",
                  systemImage: "checkmark.circle.fill").foregroundStyle(Ink.good)
        } else {
            Text(UnslothServer.unslothInstalled
                 ? "Unsloth is installed, but not its llama.cpp. Open Unsloth Studio once and load any GGUF model: it builds llama.cpp the first time."
                 : "Install Unsloth Studio from unsloth.ai. It sets up llama.cpp, which runs the models. (Homebrew's llama.cpp works too.)")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Link("Open unsloth.ai", destination: URL(string: "https://unsloth.ai")!)
                Spacer()
                Button("Check Again") { server.refresh() }
            }
            CopyableCommand("brew install llama.cpp")
        }
    }

    @ViewBuilder private var modelStep: some View {
        if server.models.isEmpty {
            Text("No models downloaded yet. Download one here, or in Unsloth Studio. Gemma 4 12B (about 7 GB) is a good start on a Mac with 16 GB or more.")
                .foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 0) {
                ForEach(server.models) { model in
                    Button { server.chosen = model.path } label: {
                        HStack {
                            Image(systemName: server.chosen == model.path ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(server.chosen == model.path ? Color.accentColor : Ink.soft)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.title)
                                Text(model.repo ?? "llama.cpp download").font(.caption).foregroundStyle(Ink.soft)
                            }
                            Spacer()
                            if !model.fits { Text("may not fit in memory").font(.caption).foregroundStyle(Ink.warn) }
                            Text(model.size).font(.caption).foregroundStyle(Ink.soft).monospacedDigit()
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField("Download", text: $download, prompt: Text(Self.suggested))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(chooseDownload)
                Button("Download") { chooseDownload() }
            }
            HStack {
                Text("A Hugging Face name with its size, like \(Self.suggested). It downloads when you start it.")
                    .font(.caption).foregroundStyle(Ink.soft)
                Spacer()
                Link("Browse", destination: URL(string: "https://huggingface.co/unsloth")!).font(.caption)
            }
            if !server.chosen.isEmpty, !FileManager.default.fileExists(atPath: server.chosen) {
                Label("\(server.chosen) downloads when you start it.", systemImage: "arrow.down.circle")
                    .font(.caption).foregroundStyle(Ink.info)
            }
        }
    }

    @ViewBuilder private var startStep: some View {
        HStack(spacing: 10) {
            switch server.state {
            case .running, .starting:
                Button("Stop") { server.stop(); trial = nil }
            default:
                Button("Start") { trial = nil; trialFailed = false; server.start() }
                    .disabled(server.chosen.isEmpty || server.serverPath == nil)
            }
            UnslothStatus(state: server.state)
            Spacer()
        }
        if case .starting = server.state, !server.lastLine.isEmpty {
            Text(server.lastLine).font(.caption.monospaced()).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle)
        }
        if case .failed(let why) = server.state {
            Text(why).font(.caption).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true)
        }
        if server.state == .running {
            HStack {
                Button(trying ? "Asking…" : "Try It") { Task { await runTrial() } }.disabled(trying)
                Text("Asks “What is the capital of Australia?”").font(.caption).foregroundStyle(Ink.soft)
            }
            if let trial {
                Label("“\(trial.reply)” in \(String(format: "%.1f", trial.seconds)) s", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Ink.good).fixedSize(horizontal: false, vertical: true)
            } else if trialFailed {
                Label("No answer. See the server's log.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Ink.warn)
            }
        }
        Text("It runs while NotchApp is open and uses about \(memoryNote) of memory. NotchApp stops it when it quits, and starts it again at launch while something uses it.")
            .font(.caption).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var useStep: some View {
        HStack {
            Button("Use for Everything") { server.use(everywhere: true) }
            Button("Use for Search Only") { server.use(everywhere: false) }
            Spacer()
        }
        .disabled(server.chosen.isEmpty)
        Text("Search answers simple questions from the model and looks up the rest on the web. It sets up “Other (OpenAI-compatible)” at \(UnslothServer.baseURL); you can change any feature back in Models.")
            .font(.caption).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        if server.inUse { Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.good) }
    }

    // MARK: Helpers

    private func step<Content: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(done ? Color(red: 0.1, green: 0.46, blue: 0.22) : Color.secondary.opacity(0.25)).frame(width: 26, height: 26)
                if done { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white) }
                else { Text("\(n)").font(.system(size: 13, weight: .semibold)) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var memoryNote: String {
        guard let model = server.models.first(where: { $0.path == server.chosen }) else { return "the model's size" }
        return ByteCountFormatter.string(fromByteCount: model.bytes + 1_000_000_000, countStyle: .memory)
    }

    private func chooseDownload() {
        let name = download.trimmingCharacters(in: .whitespaces).isEmpty ? Self.suggested : download.trimmingCharacters(in: .whitespaces)
        guard UnslothServer.isHuggingFaceName(name) else { return }
        server.chosen = name
        download = ""
    }

    private func runTrial() async {
        trying = true
        trialFailed = false
        trial = await server.tryIt()
        trialFailed = trial == nil
        trying = false
    }
}

/// A command shown to copy.
private struct CopyableCommand: View {
    let command: String
    init(_ command: String) { self.command = command }
    var body: some View {
        HStack {
            Text(command).font(.system(.caption, design: .monospaced)).foregroundStyle(Color.primary).textSelection(.enabled)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(.borderless)
            .named("Copy")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
    }
}
