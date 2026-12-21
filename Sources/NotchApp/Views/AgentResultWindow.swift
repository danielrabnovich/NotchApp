import AppKit
import SwiftUI

/// What an agent made, read in a glass window like the chat's: its write-up drawn properly
/// (headings, lists, tables, links), the other files it made, and what it did along the way.
/// While it's still at work, the steps come in live. Esc or ⌘W closes it.
@MainActor
final class AgentResultWindow {
    static let shared = AgentResultWindow()
    private var panel: ResultPanel?
    private let model = Shown()

    final class Shown: ObservableObject {
        @Published var id: UUID?
    }

    func show(_ agent: GuideAgents.Agent) {
        model.id = agent.id
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible { place(panel) }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil) }

    private func makePanel() -> ResultPanel {
        let panel = ResultPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 660))
        let host = NSHostingView(rootView: AgentResultView(shown: model).notchEnvironment())
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func place(_ panel: NSPanel) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        // Below the furthest the open notch reaches, as the chat window sits, so the notch and its
        // Banners never cover the header.
        let area = screen.visibleFrame
        let notch = NotchPresenter.shared.primary?.maxOpenSize.height ?? 300
        let top = min(area.maxY, screen.frame.maxY - notch - 12)
        var frame = panel.frame
        frame.size.height = max(panel.contentMinSize.height, min(660, top - area.minY - 12))
        frame.origin = NSPoint(x: area.midX - frame.width / 2, y: top - frame.height)
        panel.setFrame(frame, display: false)
    }
}

private final class ResultPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentMinSize = NSSize(width: 420, height: 360)
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { AgentResultWindow.shared.close() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            AgentResultWindow.shared.close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct AgentResultView: View {
    @ObservedObject var shown: AgentResultWindow.Shown
    @ObservedObject private var agents = GuideAgents.shared
    @EnvironmentObject private var settings: AppSettings
    @State private var showSteps = false
    @State private var copied = false

    private let radius: CGFloat = 22

    private var agent: GuideAgents.Agent? { agents.agents.first { $0.id == shown.id } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let agent {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        meta(agent)
                        if let text = agents.resultText(of: agent, limit: 200_000) {
                            MarkdownDocument(text: text)
                        } else if agent.isWorking {
                            working(agent)
                        } else {
                            Text(agent.summary ?? "It didn't write anything.")
                                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                        }
                        files(agent)
                        steps(agent)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 20)
                    .textSelection(.enabled)
                }
            } else {
                Spacer()
                Text("This agent's gone.").foregroundStyle(.white.opacity(0.5))
                Spacer()
            }
        }
        .background(TrayGlass(look: DynamicGlass.Look(amount: settings.glassAmount), glass: settings.usesGlass, radius: radius, minShade: 0.93))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 2) {
            if let agent {
                Button { copy(agent) } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(NotchIconButtonStyle(size: 26))
                .named("Copy the write-up")
                .disabled(agents.resultText(of: agent) == nil)
            }
            Spacer(minLength: 0)
            if let agent {
                Button { GuideAgents.shared.showInFinder(agent) } label: {
                    Image(systemName: "folder").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(NotchIconButtonStyle(size: 26))
                .named("Show its folder in Finder")
                if let file = agents.result(of: agent) {
                    Button { NSWorkspace.shared.open(file) } label: {
                        Image(systemName: "arrow.up.forward.app").font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(NotchIconButtonStyle(size: 26))
                    .named("Open in \(NSWorkspace.shared.urlForApplication(toOpen: file).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? "another app")")
                }
            }
            Button { AgentResultWindow.shared.close() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(NotchIconButtonStyle(size: 26))
                .named("Close (Esc)")
        }
        .overlay {
            Text(agent?.title ?? "Agent")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 120)
                .allowsHitTesting(false)
        }
        .foregroundStyle(.white.opacity(0.7))
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(WindowDragArea())
    }

    /// When, how long, and the job as it was handed over.
    private func meta(_ agent: GuideAgents.Agent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                stateBadge(agent)
                Text(when(agent)).foregroundStyle(.white.opacity(0.5))
            }
            .font(.system(size: 11, weight: .medium))
            Text(agent.task)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(3)
                .help(agent.task)
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func stateBadge(_ agent: GuideAgents.Agent) -> some View {
        let (text, color): (String, Color) = switch agent.state {
        case .working: ("Working", .teal)
        case .done: ("Done", .green)
        case .failed: ("Didn't finish", .orange)
        case .stopped: ("Stopped", .gray)
        }
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(color.opacity(0.16)))
    }

    private func when(_ agent: GuideAgents.Agent) -> String {
        let started = agent.started.formatted(date: .abbreviated, time: .shortened)
        guard let end = agent.finished else { return "Started \(started)" }
        let took = Duration.seconds(end.timeIntervalSince(agent.started)).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        return "\(started) · took \(took) · \(agent.steps.count) step\(agent.steps.count == 1 ? "" : "s")"
    }

    private func working(_ agent: GuideAgents.Agent) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(.teal)
            Text(agent.status).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8))
        }
        .padding(.vertical, 8)
    }

    /// Files besides the write-up (a draft, a table), each opening in its own app.
    @ViewBuilder private func files(_ agent: GuideAgents.Agent) -> some View {
        let folder = agents.folder(of: agent)
        let main = agents.result(of: agent)
        let others = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != "agent.json" && !$0.lastPathComponent.hasPrefix(".") && $0 != main }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                BlockTitle("Also made")
                FlowRow(spacing: 6) {
                    ForEach(others, id: \.self) { url in
                        Button { NSWorkspace.shared.open(url) } label: {
                            HStack(spacing: 6) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
                                Text(url.lastPathComponent).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(Capsule().fill(.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .help("Open \(url.lastPathComponent)")
                        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                    }
                }
            }
        }
    }

    /// What it did, in order: open while it's working, folded away once it's done.
    @ViewBuilder private func steps(_ agent: GuideAgents.Agent) -> some View {
        if !agent.steps.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { showSteps.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        BlockTitle("What it did")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.4))
                            .rotationEffect(.degrees(showSteps || agent.isWorking ? 90 : 0))
                    }
                }
                .buttonStyle(.plain)
                if showSteps || agent.isWorking {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(agent.steps.enumerated()), id: \.offset) { i, step in
                            HStack(spacing: 9) {
                                Image(systemName: step.icon)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.teal)
                                    .frame(width: 18)
                                Text(step.text).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                                Spacer(minLength: 8)
                                Text("+" + Duration.seconds(step.at.timeIntervalSince(agent.started)).formatted(.time(pattern: .minuteSecond)))
                                    .font(.system(size: 10, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .frame(height: 24)
                            if i < agent.steps.count - 1 {
                                Rectangle().fill(.teal.opacity(0.25)).frame(width: 1.5, height: 6).padding(.leading, 8)
                            }
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func copy(_ agent: GuideAgents.Agent) {
        guard let text = agents.resultText(of: agent, limit: 1_000_000) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
    }
}

private struct BlockTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(.white.opacity(0.5))
    }
}

/// Lays its children out in rows, wrapping when the width runs out.
private struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width == .infinity ? x : width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: - Markdown

/// A Markdown document drawn as blocks: headings, paragraphs, lists, tables, quotes, code and
/// rules, with links, bold and code inside them. Enough for what agents write.
struct MarkdownDocument: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownBlocks.parse(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(Color(red: 0.4, green: 0.72, blue: 1))
    }

    @ViewBuilder private func view(for block: MarkdownBlocks.Block) -> some View {
        switch block {
        case let .heading(level, text):
            Text(inline(text))
                .font(.system(size: level == 1 ? 21 : level == 2 ? 16 : 13.5, weight: level == 1 ? .bold : .semibold))
                .foregroundStyle(.white.opacity(level == 1 ? 1 : 0.95))
                .padding(.top, level == 1 ? 2 : 8)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph(let text):
            Text(inline(text))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.82))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case let .list(items, ordered):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(i + 1)." : "•")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(minWidth: 12, alignment: .trailing)
                        Text(inline(item.text))
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.depth) * 16)
                }
            }
        case .table(let rows):
            table(rows)
        case .quote(let text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.25)).frame(width: 2.5)
                Text(inline(text)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.white.opacity(0.85)).padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.35)))
        case .rule:
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.vertical, 4)
        }
    }

    /// A table on a card: the header row bolder, rows split by hairlines, wide ones scrolling sideways.
    private func table(_ rows: [[String]]) -> some View {
        let columns = rows.map(\.count).max() ?? 0
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { c in
                            Text(inline(c < row.count ? row[c] : ""))
                                .font(.system(size: 12, weight: r == 0 ? .semibold : .regular))
                                .foregroundStyle(.white.opacity(r == 0 ? 0.95 : 0.78))
                                .frame(maxWidth: 220, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 7)
                        }
                    }
                    if r < rows.count - 1 {
                        Rectangle().fill(.white.opacity(r == 0 ? 0.18 : 0.07)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// Markdown split into blocks (the parts `MarkdownDocument` draws).
enum MarkdownBlocks {
    enum Block: Equatable {
        case heading(Int, String)
        case paragraph(String)
        case list([Item], ordered: Bool)
        case table([[String]])
        case quote(String)
        case code(String)
        case rule
    }

    struct Item: Equatable {
        let text: String
        let depth: Int
    }

    static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var items: [Item] = []
        var ordered = false
        var table: [[String]] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
            if !items.isEmpty { blocks.append(.list(items, ordered: ordered)); items = [] }
            if !table.isEmpty { blocks.append(.table(table)); table = [] }
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if var lines = code {
                if line.hasPrefix("```") { blocks.append(.code(lines.joined(separator: "\n"))); code = nil } else { lines.append(raw); code = lines }
                continue
            }
            if line.hasPrefix("```") { flush(); code = []; continue }
            if line.isEmpty { flush(); continue }
            if let m = line.firstMatch(of: ##/^(#{1,6})\s+(.*)$/##) {
                flush()
                blocks.append(.heading(min(3, m.output.1.count), String(m.output.2)))
                continue
            }
            if line.firstMatch(of: #/^([-*_])(\s*\1){2,}$/#) != nil { flush(); blocks.append(.rule); continue }
            if line.hasPrefix("|") {
                if !paragraph.isEmpty || !items.isEmpty { let t = table; table = []; flush(); table = t }
                // The |---|---| line under the header is only layout.
                if line.allSatisfy({ "|-: ".contains($0) }) { continue }
                var cells = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.first == "" { cells.removeFirst() }
                if cells.last == "" { cells.removeLast() }
                table.append(cells)
                continue
            }
            if line.hasPrefix(">") { flush(); blocks.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))); continue }
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.count / 2
            if let m = line.firstMatch(of: #/^[-*+]\s+(.*)$/#) {
                if !paragraph.isEmpty || !table.isEmpty || (!items.isEmpty && ordered) { flush() }
                ordered = false
                items.append(Item(text: String(m.output.1), depth: min(indent, 3)))
                continue
            }
            if let m = line.firstMatch(of: #/^\d+[.)]\s+(.*)$/#) {
                if !paragraph.isEmpty || !table.isEmpty || (!items.isEmpty && !ordered) { flush() }
                ordered = true
                items.append(Item(text: String(m.output.1), depth: min(indent, 3)))
                continue
            }
            if !items.isEmpty || !table.isEmpty { flush() }
            paragraph.append(line)
        }
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return blocks
    }
}
