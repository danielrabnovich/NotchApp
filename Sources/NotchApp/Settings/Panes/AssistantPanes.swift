import NotchDesign
import SwiftUI

// The Assistant group in Settings: Search, Text, Guide and Recall each on a page of their own, each
// opening with the same card — which model it thinks with, and where your words go to get there —
// and Models, where the default lives. Search's page is `AssistantPane`; Models' is `ModelsPane`.

extension AITool {
    var pane: SettingsPane {
        switch self {
        case .search: .assistant
        case .text: .text
        case .guide: .guide
        case .recall: .recall
        }
    }
}

/// How a provider is reached, which is what its colour says everywhere in this group: green stays
/// on this Mac, orange goes out on a plan you're signed in to, blue goes out with your own key.
enum Reach {
    case device, plan, key, server

    init(_ provider: AIProvider) {
        switch provider {
        case .apple, .local: self = .device
        case .claudeCode, .codex: self = .plan
        case .custom, .customAnthropic: self = .server
        default: self = .key
        }
    }

    var tint: Color {
        switch self {
        case .device: Color(red: 0.13, green: 0.58, blue: 0.32)
        case .plan: Color(red: 0.8, green: 0.42, blue: 0.1)
        case .key: Color(red: 0.18, green: 0.46, blue: 0.92)
        case .server: Color(red: 0.43, green: 0.43, blue: 0.5)
        }
    }

    /// The same meaning as words or dots on a page or a card: `tint` is for filling a tile.
    var ink: Color {
        switch self {
        case .device: Ink.good
        case .plan: Ink.warn
        case .key: Ink.info
        case .server: Ink.soft
        }
    }

    var symbol: String {
        switch self {
        case .device: "lock.fill"
        case .plan: "person.crop.circle.badge.checkmark"
        case .key: "key.fill"
        case .server: "server.rack"
        }
    }
}

extension AIProvider {
    /// The mark on a provider's tile: what it is, not its logo.
    var glyph: String {
        switch self {
        case .apple: "apple.logo"
        case .local: "laptopcomputer"
        case .claudeCode, .codex: "terminal.fill"
        case .custom, .customAnthropic: "server.rack"
        default: "cloud.fill"
        }
    }
}

/// A provider's tile, tinted by how it's reached.
struct ProviderTile: View {
    let provider: AIProvider
    var size: CGFloat = 34

    /// The company's own mark, where NotchDesign has it.
    private var brand: String? {
        switch provider {
        case .claudeCode, .anthropic: "claude"
        case .codex, .openai: "codex"
        case .zai: "zcode"
        default: nil
        }
    }

    var body: some View {
        let tint = Reach(provider).tint
        Group {
            if let brand, BrandMark.has(brand) {
                let mark = BrandMark(tool: brand)
                mark.fill(.white, style: FillStyle(eoFill: mark.evenOdd))
                    .frame(width: size * 0.56, height: size * 0.56)
            } else {
                Image(systemName: provider.glyph)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(Ink.tile(tint)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
            .shadow(color: tint.opacity(0.3), radius: size * 0.1, y: size * 0.05)
    }
}

/// The dotted line from a feature to the model it thinks with, in the colour of how it gets there.
private struct Route: View {
    let tint: Color

    // Shapes, not a Canvas (see `Graph`).
    var body: some View {
        ZStack {
            Graph { r in
                var dots = Path()
                var x: CGFloat = 2
                while x < r.width - 9 {
                    dots.addEllipse(in: CGRect(x: x, y: r.height / 2 - 1.25, width: 2.5, height: 2.5))
                    x += 6
                }
                return dots
            }
            .fill(tint.opacity(0.75))
            Graph { r in
                var head = Path()
                head.move(to: CGPoint(x: r.width - 7, y: r.height / 2 - 4))
                head.addLine(to: CGPoint(x: r.width - 1.5, y: r.height / 2))
                head.addLine(to: CGPoint(x: r.width - 7, y: r.height / 2 + 4))
                return head
            }
            .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
        .frame(minWidth: 30, maxWidth: 64)
        .frame(height: 12)
    }
}

/// Each Assistant page's first card: the feature, the model it thinks with, and where what you ask
/// goes; a menu to give it a model of its own; and what's missing if that model can't answer yet.
struct ModelCard: View {
    let tool: AITool
    @EnvironmentObject private var s: AppSettings
    @ObservedObject private var assistant = AssistantStore.shared
    @ObservedObject private var router = SettingsRouter.shared
    @State private var claude: CLIAgent.Availability?
    @State private var codex: CLIAgent.Availability?

    private var route: ToolModel { s.route(for: tool) }
    private var own: Bool { s.hasOwnModel(tool) }

    var body: some View {
        let reach = s.runsOnThisMac(route.provider) ? Reach.device : Reach(route.provider)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsIcon(pane: tool.pane, size: 34)
                Route(tint: reach.ink)
                ProviderTile(provider: route.provider)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.modelName(for: tool))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Label(s.destination(of: route.provider), systemImage: reach.symbol)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(reach.ink)
                        .labelStyle(TightLabel())
                        .lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                picker
            }
            HStack(spacing: 6) {
                if let problem {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.warn)
                    Text(problem).foregroundStyle(Ink.soft)
                } else {
                    Text(note).foregroundStyle(Ink.soft)
                }
                Spacer(minLength: 8)
                if own {
                    Button("Use Default") { withAnimation(.snappy) { s.setModel(nil, for: tool) }; assistant.refreshStatus() }
                        .buttonStyle(.link)
                } else {
                    Button("Open Models") { router.pane = .models }
                        .buttonStyle(.link)
                }
            }
            .font(.system(size: 11.5))
        }
        .padding(.vertical, 6)
        .task { await checkPlans() }
    }

    /// What it means that it's on this model, in a line.
    private var note: String {
        if tool.onDeviceOnly {
            return own ? "Uses its own model. Your Recall history never leaves this Mac, so only models on this Mac are offered."
                       : "Uses a model on this Mac. Your Recall history never leaves it."
        }
        if tool == .guide, !own, s.aiProvider.isCloud, !s.cloudScreenQuestions {
            return "Uses Ollama, because screen questions are set to stay on this Mac (Search & Chat › Your screen)."
        }
        return own ? "Uses its own model." : "Uses the default model."
    }

    /// Why it can't answer yet, if it can't.
    private var problem: String? {
        switch route.provider {
        case .apple:
            return AppleModel.isAvailable ? nil : (AppleModel.unavailableReason ?? "Apple Intelligence isn't available on this Mac.")
        case .local:
            let wanted = s.activeModelName(for: tool)
            // This feature's own status: the default model's says nothing about Ollama when it's another one.
            if (assistant.toolStatus[tool] ?? assistant.status) == .notRunning {
                return OllamaClient.isPresent ? "Ollama isn't running. Start it in Models." : "Ollama isn't installed. Set up a model in Models."
            }
            if !assistant.installed.isEmpty, !assistant.isInstalled(wanted) { return "\(OllamaModelCatalog.displayName(wanted)) isn't downloaded. Download it in Models." }
            return nil
        case .claudeCode:
            return claude.map { $0.usable ? nil : "Claude Code isn't signed in. Sign in from Models." } ?? nil
        case .codex:
            return codex.map { $0.usable ? nil : "Codex isn't signed in. Sign in from Models." } ?? nil
        default:
            return route.provider.keyRequired && APIKeys.get(route.provider) == nil ? "No \(route.provider.shortTitle) key yet. Add one in Models." : nil
        }
    }

    // MARK: - The menu

    private var picker: some View {
        Menu {
            Button { s.setModel(nil, for: tool); assistant.refreshStatus() } label: {
                choiceLabel("Default · \(AppSettings.describe(s.defaultRoute(for: tool), settings: s))", on: !own)
            }
            Divider()
            Section("On this Mac") {
                if AppleModel.isAvailable {
                    Button { pick(ToolModel(provider: .apple)) } label: { choiceLabel("Apple Intelligence", on: own && route.provider == .apple) }
                }
                ForEach(ollamaModels, id: \.self) { name in
                    Button { pick(ToolModel(provider: .local, model: name)) } label: {
                        choiceLabel("Ollama · \(OllamaModelCatalog.displayName(name))", on: own && route == ToolModel(provider: .local, model: name))
                    }
                }
                ForEach(s.serversOnThisMac) { provider in
                    Button { pick(ToolModel(provider: provider)) } label: {
                        choiceLabel(AppSettings.describe(ToolModel(provider: provider), settings: s), on: own && route.provider == provider)
                    }
                }
                if ollamaModels.isEmpty && !AppleModel.isAvailable && s.serversOnThisMac.isEmpty {
                    Text("Download one in Models")
                }
            }
            if !tool.onDeviceOnly {
                if claude?.usable == true || codex?.usable == true {
                    Section("On your plan") {
                        if claude?.usable == true {
                            ForEach(CLIAgent.Tool.claude.suggestedModels) { choice in
                                Button { pick(ToolModel(provider: .claudeCode, model: choice.id)) } label: {
                                    choiceLabel("Claude Code · \(choice.id.isEmpty ? "its default" : choice.title)", on: own && route == ToolModel(provider: .claudeCode, model: choice.id))
                                }
                            }
                        }
                        if codex?.usable == true {
                            Button { pick(ToolModel(provider: .codex)) } label: { choiceLabel("Codex", on: own && route.provider == .codex) }
                        }
                    }
                }
                let keyed = AIProvider.allCases.filter { $0.isCloud && $0.cliTool == nil && !s.runsOnThisMac($0) && CloudLLM.config(for: $0) != nil }
                if !keyed.isEmpty {
                    Section("With your key") {
                        ForEach(keyed) { provider in
                            Button { pick(ToolModel(provider: provider)) } label: {
                                choiceLabel("\(provider.shortTitle) · \(s.cloudModel(for: provider))", on: own && route.provider == provider)
                            }
                        }
                    }
                }
            }
        } label: {
            Text("Change")
        }
        .menuStyle(.button)
        .buttonStyle(.capsule)
        .fixedSize()
    }

    private func choiceLabel(_ title: String, on: Bool) -> some View {
        Label { Text(title) } icon: { if on { Image(systemName: "checkmark") } }
    }

    private func pick(_ choice: ToolModel) {
        withAnimation(.snappy) { s.setModel(choice, for: tool) }
        assistant.refreshStatus()
    }

    private var ollamaModels: [String] { assistant.installed.map(\.name).sorted() }

    private func checkPlans() async {
        assistant.refreshStatus()
        async let c = CLIAgent.availability(.claude)
        async let x = CLIAgent.availability(.codex)
        (claude, codex) = await (c, x)
    }
}

/// An icon hugging its words (Label's default gap is wide at small sizes).
private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10, weight: .bold))
            configuration.title
        }
    }
}

extension AppSettings {
    /// The Ollama model a feature would use.
    func activeModelName(for tool: AITool) -> String {
        let r = route(for: tool)
        return r.provider == .local && !r.model.isEmpty ? r.model : ollamaModel
    }
}

/// A key combination drawn as keys, as on the keyboard.
struct Keycaps: View {
    let combo: String?

    var body: some View {
        if let combo {
            Text(combo)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .tracking(1)
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 9)
                .frame(minWidth: 40, minHeight: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                .overlay(alignment: .bottom) {
                    // The key's lower lip.
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.12)).frame(height: 2).padding(.horizontal, 3)
                }
        } else {
            Button("Set a Key") { SettingsRouter.shared.pane = .shortcuts }
        }
    }
}

// MARK: - Text

struct TextPane: View {
    @EnvironmentObject private var s: AppSettings

    var body: some View {
        SettingsPage(pane: .text) {
            Section { ModelCard(tool: .text) }
            Section {
                LabeledContent {
                    Keycaps(combo: HotKeys.combo(for: .askScreen)?.display)
                } label: {
                    RowLabel(title: "Ask about a selection", subtitle: "Select text, press this key, then ask a question or say how to change it. You can also type “ai” in the Search bar.", shown: true)
                }
            }
            AICommandsEditor()
            if s.selectionPill {
                SelectionBarEditor(showsSwitch: false)
            } else {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "rectangle.and.text.magnifyingglass")
                            .font(.system(size: 18)).foregroundStyle(Ink.soft).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("The bar over selected text is off")
                            Text("Turn it on at the top to show buttons above text you select in any app. AI Commands still work from the Search bar.")
                                .font(.caption).foregroundStyle(Ink.soft)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

// MARK: - Guide

struct GuidePane: View {
    @EnvironmentObject private var s: AppSettings

    var body: some View {
        SettingsPage(pane: .guide) {
            Section { ModelCard(tool: .guide) }
            Section("Ask") {
                LabeledContent {
                    Keycaps(combo: HotKeys.combo(for: .guide)?.display)
                } label: {
                    RowLabel(title: "Hold to ask", subtitle: "Hold the key and ask about anything on screen. Or tap it to talk hands-free; it stops listening when you pause.", shown: true)
                }
                LabeledContent {
                    Keycaps(combo: HotKeys.combo(for: .guideArea)?.display)
                } label: {
                    RowLabel(title: "Ask about an area", subtitle: "Drag a box over part of the screen, then ask. Guide only looks inside the box. Click a window to use all of it.", shown: true)
                }
                LabeledContent {
                    Keycaps(combo: HotKeys.combo(for: .guideType)?.display)
                } label: {
                    RowLabel(title: "Type instead", subtitle: "A field drops out of the notch for when you can't talk out loud. Return asks.", shown: true)
                }
                if !ScreenQuestion.hasPermission {
                    LabeledContent {
                        Button("Open Settings") { ScreenQuestion.openPrivacySettings() }
                    } label: {
                        RowLabel(title: "Screen Recording is off", subtitle: "Without it, Guide can read the controls on screen but can't see the screen itself.")
                    }
                }
            }
            Section("Answers") {
                ChoiceRow(selection: $s.guideVoice, options: GuideVoice.Mode.allCases, title: { $0.title }) {
                    RowLabel(title: "Replies", subtitle: "Spoken in this Mac's voice as they're written, or shown as text under the notch.")
                }
                Toggle(isOn: $s.guideSteps) {
                    RowLabel(title: "One step at a time", subtitle: "For things that take several steps, Guide gives you one, waits until you've done it, then looks again and gives the next.")
                }
                Toggle(isOn: $s.guideClicks) {
                    RowLabel(title: "Does it for you", subtitle: "Say “do it for me”, or ask for a task (“find a USB-C cable on Amazon and add it to my cart”), and Guide does it a step at a time while you watch. The edge of the screen glows while it’s in control: hands off until it fades, or press Esc to stop. It asks you first before anything that sends, buys, deletes or can't be undone, and never types passwords or payment details.")
                }
                if s.guideClicks {
                    ChoiceRow(selection: $s.controlGlow, options: ControlGlowStyle.allCases, title: { $0.label }) {
                        RowLabel(title: "Screen edge while it works", subtitle: s.controlGlow == .glow ? "The search bar's colours flow around your whole screen until it's your turn."
                                 : s.controlGlow == .subtle ? "The same colours as a thin line, with a faint glow."
                                 : "A white light runs along the edge, without colour.")
                    }
                    .onChange(of: s.controlGlow) { ControlGlow.shared.preview() }
                }
                if s.guideVoice == .spoken {
                    LabeledContent {
                        Button("Try It") { GuideVoice.shared.test() }
                    } label: {
                        RowLabel(title: "Voice", subtitle: "Uses the best voice installed for your language. Premium voices sound most natural; download them in System Settings › Accessibility › Spoken Content.")
                    }
                }
            }
            Section {
                Toggle(isOn: $s.guideAgents) {
                    RowLabel(title: "Background agents", subtitle: "Ask for research, a draft or a summary and Guide hands it to an agent that works while you carry on, then tells you when it's done.")
                }
                if s.guideAgents {
                    Picker(selection: $s.guideAgentModel) {
                        ForEach(CLIAgent.Tool.claude.suggestedModels) { Text($0.title).tag($0.id) }
                    } label: {
                        RowLabel(title: "Model", subtitle: "Agents run on Claude Code and count toward your Claude plan.")
                    }
                    Toggle(isOn: $s.guideAgentApps) {
                        RowLabel(title: "Can read your calendar, tasks and notes", subtitle: "So you can ask for things like “plan my week around my meetings”. Read-only: an agent can't change them.")
                    }
                    LabeledContent {
                        Button("Show in Finder") {
                            try? FileManager.default.createDirectory(at: GuideAgents.root, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(GuideAgents.root)
                        }
                    } label: {
                        RowLabel(title: "What they make", subtitle: "Each agent gets a folder. Find them in the Agents tab too.")
                    }
                }
            } header: {
                Text("Agents")
            } footer: {
                FooterText("An agent can search the web, read files on this Mac and write in its own folder, nothing more. It can't run commands, click, send anything or change your files, and it never asks for permission. Say “open what the agent made” or “stop the agent” to Guide.")
            }
            Section {
                PointerPicker()
            } header: {
                Text("Pointer")
            } footer: {
                FooterText("The pointer appears in screen shares, so others can follow along. Guide never sees NotchApp's own windows.")
            }
        }
    }
}

/// The three pointer looks as tiles, each drawn as it will look on a button.
private struct PointerPicker: View {
    @EnvironmentObject private var s: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ForEach(AppSettings.GuidePointer.allCases) { look in
                    tile(look)
                }
            }
            HStack {
                if s.guidePointer == .custom {
                    ColorPicker("Color", selection: $s.guidePointerColor, supportsOpacity: false)
                        .fixedSize()
                }
                Spacer()
                Button("Show Me") { GuideOverlay.shared.demo() }
                    .buttonStyle(.capsule)
                    .help("The pointer flies to the middle of your screen")
            }
        }
        .padding(.vertical, 6)
    }

    private func colors(_ look: AppSettings.GuidePointer) -> (fill: Color, edge: Color, glow: Color) {
        switch look {
        case .accent: (.accentColor, .white, .accentColor)
        case .notch: (.black, .white, .black)
        case .custom: (s.guidePointerColor, .white, s.guidePointerColor)
        }
    }

    private func tile(_ look: AppSettings.GuidePointer) -> some View {
        let chosen = s.guidePointer == look
        let c = colors(look)
        return Button {
            withAnimation(.snappy) { s.guidePointer = look }
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    // A light page with a button on it, so every look is judged where it'll be seen.
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(white: 0.93))
                    Capsule().fill(Color(red: 0.2, green: 0.47, blue: 0.95)).frame(width: 52, height: 20)
                        .overlay(Text("Buy").font(.system(size: 10, weight: .medium)).foregroundStyle(.white))
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(look == .notch ? .white : c.fill, lineWidth: 2)
                        .frame(width: 64, height: 32)
                        .shadow(color: c.glow.opacity(0.7), radius: 4)
                    PointerArrow()
                        .fill(c.fill)
                        .overlay(PointerArrow().stroke(c.edge, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round)))
                        .frame(width: 13, height: 21)
                        .shadow(color: c.glow.opacity(0.8), radius: 3)
                        .offset(x: 33, y: 9)
                }
                .frame(height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(look.label)
                    .font(.system(size: 12, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? Color.primary : Ink.soft)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(chosen ? Color.accentColor.opacity(0.14) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(chosen ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: chosen ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(look.label)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Guide's arrow, the same outline the overlay flies, scaled to its frame.
struct PointerArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let pts: [CGPoint] = [(0, 0), (0, 21), (5.2, 16), (9, 24.5), (12.4, 23), (8.7, 14.8), (15.5, 14.8)].map { CGPoint(x: $0.0, y: $0.1) }
        let sx = rect.width / 15.5, sy = rect.height / 24.5
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + pts[0].x * sx, y: rect.minY + pts[0].y * sy))
        for pt in pts.dropFirst() { p.addLine(to: CGPoint(x: rect.minX + pt.x * sx, y: rect.minY + pt.y * sy)) }
        p.closeSubpath()
        return p
    }
}

// MARK: - Recall

struct RecallPane: View {
    @EnvironmentObject private var s: AppSettings
    @ObservedObject private var recall = Recall.shared

    var body: some View {
        SettingsPage(pane: .recall) {
            Section { ModelCard(tool: .recall) }
            Section {
                HStack(alignment: .center, spacing: 0) {
                    figure(recall.count > 0 ? recall.count.formatted() : "None", "moments saved")
                    Divider().frame(height: 34).padding(.horizontal, 18)
                    figure(recall.bytes > 0 ? ByteCountFormatter.string(fromByteCount: recall.bytes, countStyle: .file) : "0 KB", "encrypted on this Mac")
                    Spacer(minLength: 12)
                    Button("Browse in Your Data") { DataBrowserWindow.shared.show(.recall) }
                        .buttonStyle(.capsule)
                }
                .padding(.vertical, 6)
                if recall.paused {
                    LabeledContent {
                        Button("Resume") { recall.resume() }
                    } label: {
                        RowLabel(title: "Paused", subtitle: "Paused from Search. Press Resume, or type “resume recall” in Search.", shown: true)
                    }
                }
                ChoiceRow(selection: $s.recallKeep, options: Recall.Keep.allCases, title: { $0.label }) {
                    RowLabel(title: "Keep for", subtitle: "Older moments are deleted. Recall never uses more than about 2 GB.")
                }
                if !ScreenQuestion.hasPermission {
                    LabeledContent {
                        Button("Open Settings") { ScreenQuestion.openPrivacySettings() }
                    } label: {
                        RowLabel(title: "Screen Recording is off", subtitle: "Recall keeps windows' text without it, but no pictures, and can't read apps that only draw their text.")
                    }
                }
            } header: {
                Text("History")
            } footer: {
                FooterText("Recall saves the text of the windows you use every few seconds. It skips password managers, private windows, and your screen while it's locked or shared. Try asking Search “that error in Terminal yesterday”.")
            }
        }
        .task { await Recall.shared.refreshStats() }
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
            Text(caption).font(.system(size: 11)).foregroundStyle(Ink.soft)
        }
    }
}
