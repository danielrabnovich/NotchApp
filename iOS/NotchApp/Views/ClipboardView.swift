import NotchSync
import SwiftUI
import UIKit

/// The Mac's clipboard history as cards, as the notch's Clipboard shows it: a colour is its colour,
/// a link its site, code is set in monospace, and each card says what it is, where it was copied
/// and when. Tap a card to copy it to this iPhone; hold it for what fits (open, mail, call, share,
/// or put it back on the Mac's clipboard). At the top, this iPhone's clipboard goes to the Mac.
struct ClipboardView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MacStore.self) private var macs
    @State private var search = ""
    @FocusState private var searching: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NP.sectionGap) {
                PageTitle("Clipboard", subtitle: subtitle)
                VStack(spacing: NP.gap) {
                    SendToMac()
                    if !library.clips.isEmpty { searchField }
                }
                if library.clips.isEmpty {
                    Panel {
                        HStack(spacing: 12) {
                            GlyphTile(symbol: "doc.on.clipboard", color: NP.clipboard)
                            Text("What you copy on your Mac shows up here: texts, links and colours, the latest 40. Images, files and passwords stay on the Mac.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    let pinned = filtered.filter(\.pinned)
                    let rest = filtered.filter { !$0.pinned }
                    if !pinned.isEmpty {
                        TitledSection(header: Header("Pinned", detail: "\(pinned.count)")) { ClipGrid(clips: pinned) }
                    }
                    if !rest.isEmpty {
                        TitledSection(header: Header(pinned.isEmpty ? "From your Mac" : "Recent", detail: "\(rest.count)")) {
                            ClipGrid(clips: rest)
                        }
                    }
                    if filtered.isEmpty {
                        Text("Nothing copied matches “\(search)”.").font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 20)
                    }
                }
            }
            .padding(.horizontal, NP.side)
            .padding(.bottom, 32)
            .animation(.snappy, value: library.clips)
        }
        .background(NP.background)
        .scrollDismissesKeyboard(.immediately)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var subtitle: String {
        guard let mac = macs.mac else { return "Your Mac's, once NotchApp there syncs" }
        return library.clips.isEmpty ? "From \(mac.name)" : "\(library.clips.count) from \(mac.name)"
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search what you copied", text: $search)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(NP.panel, in: .capsule)
    }

    private var filtered: [SyncClip] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return library.clips }
        return library.clips.filter {
            $0.text.localizedCaseInsensitiveContains(query) || ($0.app ?? "").localizedCaseInsensitiveContains(query)
                || ClipKind(clip: $0).label.localizedCaseInsensitiveContains(query)
        }
    }
}

// MARK: - What a copy is

/// What a copy is, worked out from its text: a colour, a link, code, an email address, a phone
/// number, a number, or text. Decides how its card looks and what holding it offers.
enum ClipKind {
    case color(Color, code: String)
    case link(URL)
    case code
    case email(String)
    case phone(String)
    case number
    case text(words: Int)

    init(clip: SyncClip) {
        let text = clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let color = Self.color(text) {
            self = .color(color, code: text)
        } else if clip.isLink, let url = URL(string: text) {
            self = .link(url)
        } else if text.wholeMatch(of: /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/) != nil {
            self = .email(text)
        } else if text.wholeMatch(of: /\+?[0-9][0-9 ()\-.]{6,18}[0-9]/) != nil, text.filter(\.isNumber).count >= 7 {
            self = .phone(text)
        } else if text.wholeMatch(of: /[-+]?[$€£]?[0-9][0-9,. ]*%?/) != nil {
            self = .number
        } else if Self.looksLikeCode(text) {
            self = .code
        } else {
            self = .text(words: text.split { $0.isWhitespace || $0.isNewline }.count)
        }
    }

    var label: String {
        switch self {
        case .color: "Colour"
        case .link: "Link"
        case .code: "Code"
        case .email: "Email"
        case .phone: "Phone"
        case .number: "Number"
        case .text(let words): words == 1 ? "1 word" : "\(words) words"
        }
    }

    var symbol: String {
        switch self {
        case .color: "paintpalette.fill"
        case .link: "link"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .email: "envelope.fill"
        case .phone: "phone.fill"
        case .number: "number"
        case .text: "text.alignleft"
        }
    }

    var tint: Color {
        switch self {
        case .color(let color, _): color
        case .link: NP.link
        case .code: .mint
        case .email: .blue
        case .phone: NP.calm
        case .number: .orange
        case .text: .secondary
        }
    }

    /// "#FF5733", "#f53", "#FF573380", "FF5733" (as Figma copies it), or "rgb(255, 87, 51)", as
    /// the Mac recognises them (bare digits need a letter, so "123456" stays a number).
    static func color(_ text: String) -> Color? {
        var hex = text
        let hashed = hex.hasPrefix("#")
        if hashed { hex.removeFirst() }
        if hex.allSatisfy(\.isHexDigit),
           hashed ? [3, 4, 6, 8].contains(hex.count) : [6, 8].contains(hex.count) && hex.contains(where: \.isLetter) {
            if hex.count <= 4 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard let v = UInt64(hex, radix: 16) else { return nil }
            let c = { (shift: UInt64) in Double((v >> shift) & 0xFF) / 255 }
            return hex.count == 8 ? Color(.sRGB, red: c(24), green: c(16), blue: c(8), opacity: c(0))
                : Color(.sRGB, red: c(16), green: c(8), blue: c(0))
        }
        if let m = text.lowercased().wholeMatch(of: /rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*(?:,\s*([0-9.]+)\s*)?\)/) {
            let r = Double(m.1) ?? 0, g = Double(m.2) ?? 0, b = Double(m.3) ?? 0
            let a = m.4.flatMap { Double($0) } ?? 1
            return Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
        }
        return nil
    }

    private static func looksLikeCode(_ text: String) -> Bool {
        let marks = ["{", "}", ";", "=>", "->", "&&", "||", "()", "</", "/>", "import ", "func ", "let ", "const ",
                     "def ", "return ", "$ ", "sudo ", "brew ", "git ", "npm ", "cd ", "#!/"]
        let hits = marks.filter { text.contains($0) }.count
        return hits >= 2 || text.hasPrefix("$ ") || text.hasPrefix("#!") || (hits >= 1 && !text.contains(". "))
    }
}

// MARK: - Cards

/// Copies as cards, two to a row, as the notch lays them out.
struct ClipGrid: View {
    let clips: [SyncClip]
    @State private var copied: UUID?
    private let columns = [GridItem(.flexible(), spacing: NP.gap), GridItem(.flexible(), spacing: NP.gap)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: NP.gap) {
            ForEach(clips) { clip in
                ClipCard(clip: clip, copied: copied == clip.id) { copy(clip) }
            }
        }
    }

    private func copy(_ clip: SyncClip) {
        let kind = ClipKind(clip: clip)
        if case .link(let url) = kind {
            UIPasteboard.general.url = url
        } else {
            UIPasteboard.general.string = clip.text
        }
        Haptics.success()
        withAnimation(.snappy) { copied = clip.id }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copied == clip.id { withAnimation(.snappy) { copied = nil } }
        }
    }
}

private struct ClipCard: View {
    @Environment(AskStore.self) private var asks
    let clip: SyncClip
    let copied: Bool
    let copy: () -> Void

    var body: some View {
        let kind = ClipKind(clip: clip)
        Button(action: copy) {
            VStack(alignment: .leading, spacing: 10) {
                content(kind)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                footer(kind)
            }
            .padding(12)
            .frame(height: 150)
            .background(NP.panel, in: .rect(cornerRadius: NP.radius - 4, style: .continuous))
            .overlay {
                if copied {
                    ZStack {
                        RoundedRectangle(cornerRadius: NP.radius - 4, style: .continuous).fill(.ultraThinMaterial)
                        Label("Copied", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(NP.calm)
                    }
                    .transition(.opacity)
                }
            }
            .contentShape(.rect(cornerRadius: NP.radius - 4))
        }
        .buttonStyle(.pressable)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: NP.radius - 4))
        .contextMenu { menu(kind) } preview: { ClipPreview(clip: clip, kind: kind) }
        .accessibilityLabel("\(kind.label): \(clip.text)")
        .accessibilityHint("Copies it to this iPhone")
    }

    @ViewBuilder private func content(_ kind: ClipKind) -> some View {
        let text = clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .color(let color, let code):
            // The colour itself, its code on it in black or white, whichever reads.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(color)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NP.hairline, lineWidth: 1)
                }
                .overlay(alignment: .bottomLeading) {
                    Text(code.uppercased())
                        .font(.caption.weight(.semibold).monospaced())
                        .foregroundStyle(Self.readsLight(color) ? Color.black.opacity(0.75) : .white.opacity(0.92))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(8)
                }
        case .link(let url):
            VStack(alignment: .leading, spacing: 6) {
                GlyphTile(symbol: "safari.fill", color: NP.link, size: 28)
                Text(url.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? text)
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(url.path().count > 1 ? url.path() : text)
                    .font(.caption).foregroundStyle(NP.link).lineLimit(2)
            }
        case .code:
            Text(text)
                .font(.caption.monospaced())
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(8)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8, style: .continuous))
        case .email, .phone:
            VStack(alignment: .leading, spacing: 8) {
                GlyphTile(symbol: kind.symbol, color: kind.tint, size: 28)
                Text(text).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
            }
        case .number:
            Text(text)
                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                .lineLimit(2).minimumScaleFactor(0.5)
        case .text:
            Text(text).font(.subheadline).lineLimit(5)
        }
    }

    /// What it is, then where it was copied and when.
    private func footer(_ kind: ClipKind) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: kind.symbol).foregroundStyle(kind.tint)
                Text(kind.label).lineLimit(1)
                Spacer(minLength: 2)
                if clip.pinned { Image(systemName: "pin.fill").foregroundStyle(NP.now) }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            Text([clip.app, Self.age(clip.date)].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
        }
    }

    @ViewBuilder private func menu(_ kind: ClipKind) -> some View {
        Button("Copy", systemImage: "doc.on.doc", action: copy)
        switch kind {
        case .link(let url):
            Link(destination: url) { Label("Open in Safari", systemImage: "safari") }
        case .email(let address):
            if let url = URL(string: "mailto:\(address)") { Link(destination: url) { Label("Write Email", systemImage: "envelope") } }
        case .phone(let number):
            if let url = URL(string: "tel:\(number.filter { $0.isNumber || $0 == "+" })") {
                Link(destination: url) { Label("Call", systemImage: "phone") }
            }
        default:
            EmptyView()
        }
        Button("Paste on Mac", systemImage: "arrow.up.doc.on.clipboard") {
            Haptics.send()
            _ = asks.command(.setClipboard, label: clip.text)
        }
        if case .link(let url) = kind {
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
        } else {
            ShareLink(item: clip.text) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        if let app = clip.app {
            Divider()
            Text("Copied in \(app), \(clip.date.formatted(date: .abbreviated, time: .shortened))")
        }
    }

    static func readsLight(_ color: Color) -> Bool {
        let c = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6 && a > 0.5
    }

    static func age(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 60 ? "now" : date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))
    }
}

/// Holding a card: all of it, where it came from and when.
private struct ClipPreview: View {
    let clip: SyncClip
    let kind: ClipKind

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .color(let color, let code) = kind {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color).frame(height: 140)
                Text(code.uppercased()).font(.title3.weight(.semibold).monospaced())
            } else {
                Text(clip.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(kind.isCode ? .callout.monospaced() : .body)
                    .foregroundStyle(kind.isLink ? NP.link : .primary)
                    .lineLimit(16)
            }
            if clip.truncated {
                Text("Shortened: the full text is on your Mac.").font(.caption).foregroundStyle(.orange)
            }
            Label([clip.app, clip.date.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "),
                  systemImage: kind.symbol)
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 320, alignment: .leading)
        .background(NP.panel)
    }
}

private extension ClipKind {
    var isCode: Bool { if case .code = self { true } else { false } }
    var isLink: Bool { if case .link = self { true } else { false } }
}

/// This iPhone's clipboard to the Mac's, through iOS's paste button (no permission prompt).
private struct SendToMac: View {
    @Environment(AskStore.self) private var asks
    @State private var sent: UUID?

    var body: some View {
        Panel {
            HStack(spacing: 12) {
                GlyphTile(symbol: "arrow.up.doc.on.clipboard", color: NP.clipboard)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Paste on your Mac").font(.headline)
                    Text(status).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 8)
                PasteButton(payloadType: String.self) { strings in
                    guard let text = strings.first, !text.isEmpty else { return }
                    Task { @MainActor in
                        Haptics.send()
                        sent = asks.command(.setClipboard, label: text)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
                .tint(NP.clipboard)
            }
        }
        .animation(.snappy, value: status)
    }

    private var status: String {
        guard let id = sent else { return "Puts what you copied on this iPhone on the Mac's clipboard." }
        guard let reply = asks.replies[id] else { return "Sending…" }
        return reply.text
    }
}
