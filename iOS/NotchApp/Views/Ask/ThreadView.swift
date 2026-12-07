import NotchDesign
import NotchSync
import SwiftUI

/// One conversation with the Mac: what you asked, and its answers as they're written.
struct ThreadView: View {
    @Environment(AskStore.self) private var asks
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    let conversation: UUID

    var body: some View {
        let exchanges = asks.conversation(conversation)?.exchanges ?? []
        let macChat = library.chat(conversation)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    // A chat from the Mac's chat window: what was said there, then what's asked from here.
                    if let macChat {
                        ForEach(Array(macChat.lines.enumerated()), id: \.offset) { _, line in
                            if line.user {
                                AskedText(text: line.text)
                            } else {
                                VStack(alignment: .leading, spacing: 10) {
                                    MarkdownText(line.text).textSelection(.enabled)
                                    SourceChips(sources: line.sources)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    ForEach(exchanges) { exchange in
                        Asked(request: exchange.request)
                        if exchange.request.mode == .guide {
                            GuideRunView(request: exchange.request, reply: exchange.reply).id(exchange.id)
                        } else {
                            Answer(request: exchange.request, reply: exchange.reply).id(exchange.id)
                        }
                    }
                }
                .padding(NP.side)
            }
            .background(NP.background)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: exchanges.last?.reply?.guide?.number) { _, _ in
                // The next Guide step: its picture and buttons into view.
                if let last = exchanges.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            .onChange(of: exchanges.last?.reply?.text) { _, _ in
                if let last = exchanges.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            .onChange(of: exchanges.last?.reply?.state) { old, new in
                // The Mac finished while you watched: a tap on the wrist, as the notch chimes.
                guard old == .working || old == nil else { return }
                if new == .done { Haptics.success() } else if new == .failed { Haptics.warning() }
            }
            .onChange(of: exchanges.count) { _, _ in
                if let last = exchanges.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
        .safeAreaInset(edge: .bottom) {
            let guide = exchanges.first?.request.mode == .guide
            // A Guide thread takes a follow-up once its run is over (one at a time on the Mac).
            let runOver = exchanges.last?.reply.map { $0.guide?.isFinal == true || $0.state != .working } ?? false
            if exchanges.first?.request.mode != .agent, !guide || runOver {
                Composer(conversation: conversation, guideThread: guide) { _ in }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
        }
        .toolbar {
            if let first = exchanges.first, macChat == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        let all = exchanges.compactMap { $0.reply?.text }.filter { !$0.isEmpty }.joined(separator: "\n\n")
                        if !all.isEmpty {
                            Button("Copy Answers", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = all
                                Haptics.success()
                            }
                            ShareLink(item: all, subject: Text(first.request.text)) { Label("Share", systemImage: "square.and.arrow.up") }
                            Divider()
                        }
                        Button("Delete Conversation", systemImage: "trash", role: .destructive) {
                            Haptics.remove()
                            asks.delete(conversation)
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
        }
        .navigationTitle(macChat.map { $0.title.isEmpty ? "Chat" : $0.title } ?? (exchanges.first?.request.mode == .agent ? "Agent" : "Ask"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct Asked: View {
    let request: SyncRequest
    var body: some View { AskedText(text: request.text) }
}

private struct AskedText: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            Text(text)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background(Color.accentColor.opacity(0.16), in: .rect(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
                }
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = text
                        Haptics.success()
                    }
                }
        }
    }
}

private struct Answer: View {
    let request: SyncRequest
    let reply: SyncReply?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(request.mode == .agent ? "Agent on your Mac" : "Your Mac", systemImage: request.mode == .agent ? "person.fill.checkmark" : "laptopcomputer")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let reply {
                if !reply.text.isEmpty {
                    MarkdownText(reply.text)
                        .textSelection(.enabled)
                        .foregroundStyle(reply.state == .failed ? .secondary : .primary)
                }
                if reply.state == .working {
                    Label(reply.stage ?? "Working…", systemImage: "ellipsis")
                        .symbolEffect(.variableColor.iterative)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                SourceChips(sources: reply.sources)
                if !reply.files.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(request.mode == .agent ? "Made on your Mac" : "On your Mac").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        RowGroup(data: reply.files.map(FileName.init), inset: 52) { file in
                            HStack(spacing: 12) {
                                GlyphTile(symbol: FileName.symbol(file.name), color: NP.files, size: 28)
                                Text(file.name).font(.subheadline).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .contextMenu {
                                Button("Copy Name", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = file.name
                                    Haptics.success()
                                }
                            }
                        }
                    }
                }
                if reply.state == .failed {
                    Label("Didn't finish", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(NP.now)
                }
            } else {
                Label("Sent. Waiting for your Mac…", systemImage: "paperplane")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .symbolEffect(.pulse)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .contextMenu {
            if let text = reply?.text, !text.isEmpty {
                Button("Copy Answer", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = text
                    Haptics.success()
                }
                ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
    }
}

private struct FileName: Identifiable {
    let name: String
    var id: String { name }

    static func symbol(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": "doc.richtext.fill"
        case "md", "txt", "rtf": "doc.text.fill"
        case "png", "jpg", "jpeg", "heic", "gif": "photo.fill"
        case "csv", "xlsx", "numbers": "tablecells.fill"
        case "zip": "doc.zipper"
        default: "doc.fill"
        }
    }
}

/// Answers are Markdown, drawn as the notch's chat window draws them: ``` fenced code as a
/// syntax-coloured block with its language and a copy button, `inline code` in monospace, headings,
/// bullets and numbered lists, quotes and rules; bold, italics and links inline.
struct MarkdownText: View {
    private let blocks: [Block]

    init(_ text: String) {
        // Citation marks ("[1]") point at the sources, which are shown as chips below instead.
        let uncited = text.replacingOccurrences(of: #"\s?\[\d+(,\s?\d+)*\]"#, with: "", options: .regularExpression)
        blocks = Self.parse(uncited)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case let .paragraph(text):
                    Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
                case let .heading(text, level):
                    Text(Self.inline(text))
                        .font(level == 1 ? .title3.weight(.bold) : level == 2 ? .headline : .subheadline.weight(.semibold))
                        .padding(.top, 4)
                case let .list(items):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.marker)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .frame(minWidth: item.marker.count > 1 ? 20 : 8, alignment: .trailing)
                                Text(Self.inline(item.text))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.leading, CGFloat(item.depth) * 16)
                        }
                    }
                case let .quote(text):
                    HStack(spacing: 10) {
                        Capsule().fill(Color.secondary.opacity(0.4)).frame(width: 3)
                        Text(Self.inline(text)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                case let .code(code, language):
                    CodeBlock(code: code, language: language)
                case .rule:
                    Rectangle().fill(NP.hairline).frame(height: 1).padding(.vertical, 4)
                }
            }
        }
        .textSelection(.enabled)
    }

    enum Block {
        case paragraph(String)
        case heading(String, level: Int)
        case list([ListItem])
        case quote(String)
        case code(String, language: String?)
        case rule
    }

    struct ListItem {
        let marker: String
        let text: String
        let depth: Int
    }

    /// Line by line: fences open and close code (one still open while the answer streams in is
    /// already a block), consecutive list lines make one list, consecutive text lines one paragraph.
    static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var items: [ListItem] = []
        var quote: [String] = []
        var code: [String]?
        var language: String?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
            if !items.isEmpty { blocks.append(.list(items)); items = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }

        for raw in text.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n"), language: language))
                    code = nil
                } else {
                    flush()
                    code = []
                    let tag = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    language = tag.isEmpty ? nil : tag
                }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if trimmed.isEmpty { flush(); continue }

            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if trimmed.hasPrefix("#") {
                flush()
                let level = trimmed.prefix { $0 == "#" }.count
                blocks.append(.heading(trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces), level: level))
            } else if ["---", "***", "___"].contains(trimmed) {
                flush()
                blocks.append(.rule)
            } else if trimmed.hasPrefix(">") {
                if !paragraph.isEmpty || !items.isEmpty { flush() }
                quote.append(trimmed.drop { $0 == ">" }.trimmingCharacters(in: .whitespaces))
            } else if let bullet = ["- ", "* ", "• ", "+ "].first(where: trimmed.hasPrefix) {
                if !paragraph.isEmpty || !quote.isEmpty { flush() }
                items.append(ListItem(marker: "•", text: String(trimmed.dropFirst(bullet.count)), depth: min(indent / 2, 3)))
            } else if let match = trimmed.firstMatch(of: /^(\d{1,3})[.)]\s+(.*)$/) {
                if !paragraph.isEmpty || !quote.isEmpty { flush() }
                items.append(ListItem(marker: "\(match.1).", text: String(match.2), depth: min(indent / 2, 3)))
            } else if !items.isEmpty, indent >= 2 {
                // A wrapped list item's next line.
                let last = items.removeLast()
                items.append(ListItem(marker: last.marker, text: last.text + " " + trimmed, depth: last.depth))
            } else {
                if !items.isEmpty || !quote.isEmpty { flush() }
                paragraph.append(trimmed)
            }
        }
        if let lines = code, !lines.isEmpty { flush(); blocks.append(.code(lines.joined(separator: "\n"), language: language)) }
        flush()
        return blocks
    }

    /// Bold, italics and links as Markdown says; `inline code` in monospace on a faint tint.
    static func inline(_ text: String) -> AttributedString {
        var out = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in out.runs where run.inlinePresentationIntent?.contains(.code) == true {
            out[run.range].font = .system(.callout, design: .monospaced).weight(.medium)
            out[run.range].backgroundColor = Color.primary.opacity(0.08)
        }
        return out
    }
}

/// Code from an answer, as the notch's chat shows it: syntax-coloured in Xcode's dark palette on a
/// dark panel (in light mode too, as code editors do), its language over it, a copy button, and
/// long lines scrolling sideways rather than wrapping.
private struct CodeBlock: View {
    let code: String
    let language: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language?.lowercased() ?? "code")
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    Haptics.success()
                    withAnimation(.snappy) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(.snappy) { copied = false }
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(copied ? 0.9 : 0.6))
                        .contentTransition(.symbolEffect(.replace))
                        .padding(.vertical, 6).padding(.leading, 10)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 14).padding(.trailing, 10)
            .padding(.top, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(SyntaxHighlighter.highlight(code, language: language))
                    .font(.system(.footnote, design: .monospaced))
                    .lineSpacing(3)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.1), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// An answer's sources, as chips that open them.
struct SourceChips: View {
    let sources: [SyncReply.Source]

    var body: some View {
        if !sources.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sources, id: \.self) { source in
                        Link(destination: source.url) {
                            Label(source.url.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? source.title,
                                  systemImage: "globe")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(NP.panel, in: .capsule)
                        }
                        .contextMenu {
                            Text(source.title)
                            Button("Copy Link", systemImage: "link") {
                                UIPasteboard.general.url = source.url
                                Haptics.success()
                            }
                            ShareLink(item: source.url) { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                    }
                }
            }
        }
    }
}
