import Foundation

/// The assistant's features, each of which may think with its own model: Search (and the chat it
/// carries on in), Text (AI Commands and Ask About This on a selection), Guide, and Recall.
///
/// A feature marks its work with `AITool.$current.withValue(.guide) { … }`; every model call made
/// inside (however deep) then uses that feature's model, through `AppSettings.route(for:)`. Work
/// that isn't marked (briefs, nudges, meeting notes) uses the default model from Settings › Models.
enum AITool: String, CaseIterable, Identifiable, Sendable {
    case search, text, guide, recall

    var id: String { rawValue }

    @TaskLocal static var current: AITool?

    /// A model picked for just this work, over the feature's own (a chat switched to another model
    /// mid-conversation). Never stored; Settings' choices stay as they are.
    @TaskLocal static var pinned: ToolModel?

    /// Where the model calls made inside this work note what answered (see `ModelUsage`).
    @TaskLocal static var usage: ModelUsage?

    /// Recall promises its text never leaves the Mac: only models on this Mac may answer from it.
    var onDeviceOnly: Bool { self == .recall }

    var title: String {
        switch self {
        case .search: "Search & Chat"
        case .text: "Text"
        case .guide: "Guide"
        case .recall: "Recall"
        }
    }
}

/// A feature's own model: a provider, and a model of that provider's ("" for the one picked for the
/// provider in Settings › Models).
struct ToolModel: Equatable, Hashable, Sendable {
    var provider: AIProvider
    var model: String

    var encoded: String { model.isEmpty ? provider.rawValue : "\(provider.rawValue)|\(model)" }

    init(provider: AIProvider, model: String = "") {
        self.provider = provider
        self.model = model
    }

    init?(encoded: String) {
        let parts = encoded.split(separator: "|", maxSplits: 1).map(String.init)
        guard let first = parts.first, let provider = AIProvider(rawValue: first) else { return nil }
        self.init(provider: provider, model: parts.count > 1 ? parts[1] : "")
    }
}

extension AppSettings {
    /// The model a feature uses: its own if one is picked (and allowed), else the default.
    func route(for tool: AITool?) -> ToolModel {
        guard let tool else { return ToolModel(provider: aiProvider) }
        // A chat's own pick wins, except where the work must stay on this Mac (Recall).
        if let pinned = AITool.pinned, !tool.onDeviceOnly || runsOnThisMac(pinned.provider) { return pinned }
        if let own = toolModels[tool.rawValue].flatMap(ToolModel.init(encoded:)), !tool.onDeviceOnly || runsOnThisMac(own.provider) {
            return own
        }
        return defaultRoute(for: tool)
    }

    /// The model a feature uses when it has none of its own.
    func defaultRoute(for tool: AITool) -> ToolModel {
        // On the default, work that must stay on this Mac runs on a model here when the
        // default is in the cloud: Recall always, Guide (on Ollama) unless the screen may be sent.
        if !runsOnThisMac(aiProvider) {
            if tool.onDeviceOnly { return onDeviceDefault }
            if tool == .guide, !cloudScreenQuestions { return ToolModel(provider: .local) }
        }
        return ToolModel(provider: aiProvider)
    }

    /// The model on this Mac to use when none was picked: Ollama where there is one, else a server
    /// here (Unsloth), else Apple's.
    private var onDeviceDefault: ToolModel {
        Self.onDeviceDefault(ollama: OllamaClient.isPresent, server: serversOnThisMac.first, apple: AppleModel.isAvailable)
    }

    static func onDeviceDefault(ollama: Bool, server: AIProvider?, apple: Bool) -> ToolModel {
        if ollama { return ToolModel(provider: .local) }
        if let server { return ToolModel(provider: server) }
        return ToolModel(provider: apple ? .apple : .local)
    }

    /// OpenAI- or Anthropic-compatible servers on this Mac that are set up.
    var serversOnThisMac: [AIProvider] {
        [.custom, .customAnthropic].filter { provider in
            guard runsOnThisMac(provider), !cloudModel(for: provider).isEmpty else { return false }
            return cloudBaseURL(for: provider) != UnslothServer.baseURL || UnslothServer.shared.canRun
        }
    }

    /// Whether the feature has a model of its own (rather than the default).
    func hasOwnModel(_ tool: AITool) -> Bool {
        guard let own = toolModels[tool.rawValue].flatMap(ToolModel.init(encoded:)) else { return false }
        return !tool.onDeviceOnly || runsOnThisMac(own.provider)
    }

    /// Where its requests go, for the line under a feature's model.
    func destination(of provider: AIProvider) -> String {
        runsOnThisMac(provider) ? "Stays on this Mac" : provider.destination
    }

    /// Whether `provider` runs on this Mac: Apple's model, Ollama, or an OpenAI- or
    /// Anthropic-compatible server at a local address (Unsloth's llama.cpp, LM Studio).
    func runsOnThisMac(_ provider: AIProvider) -> Bool {
        if !provider.isCloud { return true }
        guard [.custom, .customAnthropic].contains(provider), let url = URL(string: cloudBaseURL(for: provider)) else { return false }
        return CloudLLM.isThisMac(url)
    }

    func setModel(_ choice: ToolModel?, for tool: AITool) {
        if let choice { toolModels[tool.rawValue] = choice.encoded } else { toolModels.removeValue(forKey: tool.rawValue) }
    }

    /// The provider for the work running now (the feature it belongs to, if any).
    var activeProvider: AIProvider { route(for: AITool.current).provider }

    /// The model name for `provider` in the work running now: the feature's own pick, else the
    /// provider's model from Settings › Models.
    func activeModel(for provider: AIProvider) -> String {
        let route = route(for: AITool.current)
        if route.provider == provider, !route.model.isEmpty { return route.model }
        return provider == .local ? ollamaModel : cloudModel(for: provider)
    }

    /// The model this feature uses, said plainly ("Claude Code · Haiku", "Ollama · qwen3.5:9b").
    func modelName(for tool: AITool?) -> String {
        let route = route(for: tool)
        return Self.describe(route, settings: self)
    }

    static func describe(_ route: ToolModel, settings s: AppSettings) -> String {
        let model = route.model.isEmpty ? (route.provider == .local ? s.ollamaModel : s.cloudModel(for: route.provider)) : route.model
        switch route.provider {
        case .apple: return "Apple Intelligence"
        case .local: return "Ollama · \(OllamaModelCatalog.displayName(model))"
        case .claudeCode:
            let title = CLIAgent.Tool.claude.suggestedModels.first { $0.id == model }?.title ?? model
            let plain = title.components(separatedBy: " (").first ?? title
            return "Claude Code · " + (model.isEmpty ? "its default" : plain)
        case .codex: return "Codex" + (model.isEmpty ? "" : " · \(model)")
        case .custom where s.cloudBaseURL(for: .custom) == UnslothServer.baseURL: return "Unsloth · \(model)"
        default: return route.provider.shortTitle + (model.isEmpty ? "" : " · \(model)")
        }
    }
}

extension AIProvider {
    /// The title without its explanation in brackets ("Claude Code", "Anthropic").
    var shortTitle: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .local: "Ollama"
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .anthropic: "Anthropic"
        case .zai: "Z.ai"
        case .customAnthropic, .custom: "Your server"
        default: title
        }
    }

    /// Where a request goes, said for the privacy line under a feature's model.
    var destination: String {
        switch self {
        case .apple, .local: "Stays on this Mac"
        case .claudeCode: "Sent to Anthropic, on your Claude plan"
        case .codex: "Sent to OpenAI, on your ChatGPT plan"
        case .custom, .customAnthropic: "Sent to your own server"
        default: "Sent to \(shortName) with your key"
        }
    }
}
