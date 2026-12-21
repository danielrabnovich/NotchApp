import AppKit
import SwiftUI

/// Your Data: everything NotchApp keeps about you, to look through and delete. Recall's captures
/// (by day, with their pictures and text), recorded calls (transcripts, notes, sound), clipboard
/// history, saved chats, and the other files it keeps. Opened here in memory only: browsing never
/// writes anything in the clear.
///
/// Drawn as Settings is (the vibrant sidebar, the page title in a notch hanging from the top), with
/// one thing of its own: every app gets the colour of its icon, so a day in Recall reads as a ribbon
/// of the apps you had in front of you, and the same colour marks each capture under it.
@MainActor
final class DataBrowserWindow {
    static let shared = DataBrowserWindow()
    private var window: NSWindow?
    private let model = DataBrowserModel()

    func show(_ section: DataSection? = nil) {
        if let section { model.section = section }
        if window == nil {
            let host = NSHostingController(rootView: DataBrowserView(model: model)
                .environmentObject(AppSettings.shared))
            // Only a minimum: a long list's own size would otherwise stretch the window to fit it all.
            host.sizingOptions = [.minSize]
            let w = NSWindow(contentViewController: host)
            w.title = "Your Data"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 1080, height: 700))
            w.contentMinSize = NSSize(width: 860, height: 520)
            w.center()
            w.setFrameAutosaveName("NotchAppYourData")
            window = w
            // Closed, it lets go of everything it showed (the views' pictures and lists, the grid's
            // cache): it was kept whole between opens, pictures and all, for the rest of the session.
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { DataBrowserWindow.shared.released() }
            }
        }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private var closeObserver: NSObjectProtocol?

    private func released() {
        // After this turn of the run loop: the window is still closing. Unless it was opened again meanwhile.
        let closing = window
        DispatchQueue.main.async {
            guard let closing, self.window === closing, !closing.isVisible else { return }
            if let observer = self.closeObserver { NotificationCenter.default.removeObserver(observer) }
            self.closeObserver = nil
            closing.contentViewController = nil
            self.window = nil
            PictureCache.shared.removeAll()
        }
    }

    /// Debug: in front of everything (it's behind the active app otherwise), or closed.
    func debugFront(_ front: Bool) {
        if front { window?.orderFrontRegardless() } else { window?.close() }
    }

    /// Debug: resize the content.
    func debugSize(_ w: CGFloat, _ h: CGFloat) { window?.setContentSize(NSSize(width: w, height: h)) }

    /// Debug: the window as a PNG.
    func debugSnapshot(to url: URL) {
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: url) }
    }
}

enum DataSection: String, CaseIterable, Identifiable {
    case recall, calls, clipboard, chats, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recall: "Recall"
        case .calls: "Calls"
        case .clipboard: "Clipboard"
        case .chats: "Chats"
        case .other: "Other Files"
        }
    }

    var icon: String {
        switch self {
        case .recall: "clock.arrow.circlepath"
        case .calls: "waveform"
        case .clipboard: "doc.on.clipboard.fill"
        case .chats: "bubble.left.and.bubble.right.fill"
        case .other: "folder.fill"
        }
    }

    /// The hue each already has elsewhere in NotchApp: Recall's indigo in Search, the Shelf's orange
    /// (where the clipboard lives), the chat window's blue.
    var tint: Color {
        switch self {
        case .recall: .indigo
        case .calls: Color(red: 0.2, green: 0.72, blue: 0.42)
        case .clipboard: .orange
        case .chats: messageBlue
        case .other: .gray
        }
    }

    /// What it is, in a line, under the title.
    var blurb: String {
        switch self {
        case .recall: "Windows you've had in front of you, captured every few seconds so you can find them again."
        case .calls: "Calls you chose to record or transcribe: what was said, the notes, and the sound."
        case .clipboard: "What you've copied. Pinned items stay when you clear the rest."
        case .chats: "Conversations with the assistant you've kept."
        case .other: "Everything else NotchApp keeps in its folder: tasks, indexes and downloaded models."
        }
    }

    func counted(_ n: Int) -> String {
        let noun: (String, String) = switch self {
        case .recall: ("capture", "captures")
        case .calls: ("call", "calls")
        case .clipboard: ("item", "items")
        case .chats: ("chat", "chats")
        case .other: ("file", "files")
        }
        return "\(n.formatted()) \(n == 1 ? noun.0 : noun.1)"
    }
}

/// Sizes and counts, worked out in the background.
@MainActor
final class DataBrowserModel: ObservableObject {
    @Published var section: DataSection = .recall
    @Published private(set) var sizes: [DataSection: Int64] = [:]
    /// Recall's and Other Files' counts; the rest come from their stores.
    @Published private(set) var counts: [DataSection: Int] = [:]

    nonisolated static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NotchApp", isDirectory: true)

    /// Kept by a section of its own, or not data at all (the command socket).
    nonisolated static let known: Set<String> = ["Recall", "Meetings", "Clipboard", "Chats.json", "notch.sock"]

    func refresh() {
        Task.detached(priority: .utility) {
            let root = DataBrowserModel.root
            func size(_ names: [String]) -> Int64 { names.reduce(0) { $0 + DataBrowserModel.bytes(at: root.appendingPathComponent($1)) } }
            let rest = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
                .filter { !DataBrowserModel.known.contains($0) && !$0.hasPrefix(".") }
            let out: [DataSection: Int64] = [.recall: size(["Recall"]), .calls: size(["Meetings"]), .clipboard: size(["Clipboard"]),
                                             .chats: size(["Chats.json"]), .other: size(rest)]
            let captures = RecallStore.shared.days().reduce(0) { $0 + $1.count }
            await MainActor.run {
                self.sizes = out
                self.counts = [.recall: captures, .other: rest.count]
            }
        }
    }

    /// A file's size, or everything in a folder.
    nonisolated static func bytes(at url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize).flatMap { $0 }.map(Int64.init) ?? 0
        }
        var total: Int64 = 0
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }

    nonisolated static func format(_ bytes: Int64) -> String {
        bytes == 0 ? "Empty" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct DataBrowserView: View {
    @ObservedObject var model: DataBrowserModel
    @ObservedObject private var calls = MeetingAssistant.shared
    @ObservedObject private var clipboard = ClipboardHistory.shared
    @ObservedObject private var chats = ChatStore.shared

    private func count(_ section: DataSection) -> Int? {
        switch section {
        case .calls: calls.meetings.count
        case .clipboard: clipboard.clips.count
        case .chats: chats.history.count
        default: model.counts[section]
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            DataSidebar(model: model)
                .frame(width: 224)
            Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.6)).frame(width: 1)
            VStack(spacing: 0) {
                DataHeader(section: model.section, count: count(model.section), bytes: model.sizes[model.section])
                Group {
                    switch model.section {
                    case .recall: RecallBrowser(onChange: model.refresh)
                    case .calls: CallsBrowser(onChange: model.refresh)
                    case .clipboard: ClipboardBrowser(onChange: model.refresh)
                    case .chats: ChatsBrowser(onChange: model.refresh)
                    case .other: OtherFilesBrowser()
                    }
                }
                // Switch instantly, as Settings does.
                .id(model.section)
                .transaction { $0.animation = nil }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(NotchControl.page)
        }
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 520)
    }
}

// MARK: - Frame: sidebar and header

private struct DataSidebar: View {
    @ObservedObject var model: DataBrowserModel
    @State private var hovered: DataSection?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("YOUR DATA")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                ForEach(DataSection.allCases) { row($0) }
            }
            .padding(.horizontal, 8)
            .padding(.top, 52)
            Spacer(minLength: 0)
            footer
                .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.5)).frame(height: 1) }
        }
        .background(VisualEffect(material: .sidebar))
    }

    private func row(_ section: DataSection) -> some View {
        let selected = model.section == section
        return Button { model.section = section } label: {
            HStack(spacing: 9) {
                IconBadge(symbol: section.icon, tint: section.tint, size: 20)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let bytes = model.sizes[section] {
                    Text(DataBrowserModel.format(bytes))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.22) : hovered == section ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? section : (hovered == section ? nil : hovered) }
    }

    /// Where it all is, and how it's kept.
    private var footer: some View {
        HStack(spacing: 9) {
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.green.gradient))
            VStack(alignment: .leading, spacing: 0) {
                Text("Encrypted").font(.system(size: 12, weight: .semibold))
                Text("\(DataBrowserModel.format(model.sizes.values.reduce(0, +))) on this Mac")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { NSWorkspace.shared.activateFileViewerSelecting([DataBrowserModel.root]) } label: {
                Image(systemName: "folder").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .named("Show in Finder")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .help("Recall, calls, clipboard and chats are encrypted with a key in your login Keychain that only NotchApp can use. What you look at here is opened in memory, never written out in the clear.")
    }

}

/// The section's title in a black notch hanging from the top edge, as Settings' pages have it: how
/// many things it keeps in the left wing, how much room in the right, what it is underneath.
private struct DataHeader: View {
    let section: DataSection
    let count: Int?
    let bytes: Int64?

    private static let height: CGFloat = 34

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 12) {
                ZStack(alignment: .trailing) {
                    Color.clear.frame(height: 1)
                    if let count, count > 0 { wing(section.counted(count), symbol: nil) }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                HStack(spacing: 7) {
                    IconBadge(symbol: section.icon, tint: section.tint, size: 18)
                    Text(section.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 22)
                .frame(height: Self.height)
                .background(NotchShape(topRadius: 7, bottomRadius: 13, roundness: NotchShape.circle).fill(Color.black))
                .padding(.horizontal, -7)
                .fixedSize()
                ZStack(alignment: .leading) {
                    Color.clear.frame(height: 1)
                    if let bytes, bytes > 0 { wing(DataBrowserModel.format(bytes), symbol: section == .other ? nil : "lock.fill") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: Self.height, alignment: .top)
            Text(section.blurb)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: 460)
                .padding(.horizontal, 24)
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    private func wing(_ text: String, symbol: String?) -> some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)) }
            Text(text).font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .padding(.top, 7)
    }
}

// MARK: - Shared bits

/// The cards on the page: a shade lighter than it in dark mode, white in light, as Settings' groups.
private let cardFill = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.055) : .white
})

private extension View {
    func card(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
    }
}

/// The model's **bold** and `code` drawn as such, its line breaks kept.
private func markdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
}

/// A small grey label over a block, as Settings' section titles.
private struct BlockLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
    }
}

/// An app's icon from its bundle ID (cached by the system).
private struct BundleIcon: View {
    let bundleID: String?
    var size: CGFloat = 16

    var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed").frame(width: size, height: size).foregroundStyle(.secondary)
        }
    }
}

/// Each app's own colour, taken from its icon: the average of its coloured pixels, brightened so
/// it reads on the dark page. An all-grey icon (Terminal, Finder's sidebar apps) stays grey.
@MainActor
private enum AppTint {
    private static var cache: [String: Color] = [:]

    static func of(_ bundleID: String?) -> Color {
        guard let bundleID else { return .gray }
        if let known = cache[bundleID] { return known }
        let color = compute(bundleID) ?? .gray
        cache[bundleID] = color
        return color
    }

    private static func compute(_ bundleID: String) -> Color? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let side = 24
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        var r = 0.0, g = 0.0, b = 0.0, weight = 0.0
        for x in 0..<side {
            for y in 0..<side {
                guard let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.5 else { continue }
                let hi = max(c.redComponent, c.greenComponent, c.blueComponent), lo = min(c.redComponent, c.greenComponent, c.blueComponent)
                // Coloured pixels count far more than the white and black ones around them.
                let w = 0.04 + pow(hi - lo, 2)
                r += c.redComponent * w; g += c.greenComponent * w; b += c.blueComponent * w; weight += w
            }
        }
        guard weight > 0 else { return nil }
        let mean = NSColor(deviceRed: r / weight, green: g / weight, blue: b / weight, alpha: 1)
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, a: CGFloat = 0
        mean.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &a)
        return Color(hue: hue, saturation: sat < 0.12 ? sat : min(0.85, max(0.5, sat * 1.3)), brightness: max(0.7, min(0.95, bri * 1.2)))
    }
}

/// Nothing kept in this section: its badge, faded, and a line.
private struct EmptyNote: View {
    let section: DataSection
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            IconBadge(symbol: section.icon, tint: section.tint, size: 44)
                .saturation(0.2)
                .opacity(0.7)
            Text(text).font(.system(size: 15, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 40)
    }
}

/// A row in a section's own list, lit as the sidebar's are.
private struct PickRow<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.22) : hovering ? Color.primary.opacity(0.06) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A section that's a list on the left and the picked thing on the right. Picks the newest at first,
/// so the right never starts empty.
private struct ListAndDetail<Item: Identifiable, Top: View, Row: View, Detail: View, Footer: View>: View where Item.ID == UUID {
    let items: [Item]
    @Binding var selected: UUID?
    /// The detail brings its own scrolling (a conversation that keeps its field in place).
    var detailScrolls = true
    /// Over the list: a search field.
    @ViewBuilder let top: () -> Top
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let detail: (Item) -> Detail
    /// Under the list: what acts on all of it.
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                top()
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 2) {
                            ForEach(items) { item in
                                PickRow(selected: selected == item.id) { selected = item.id } content: { row(item) }
                                    .id(item.id)
                            }
                            if items.isEmpty {
                                Text("Nothing matches").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 24)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 14)
                    }
                    .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack { footer(); Spacer(minLength: 0) }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(NotchControl.page)
            }
            .frame(width: 300)
            Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.5)).frame(width: 1).padding(.bottom, 14)
            Group {
                if let item = items.first(where: { $0.id == selected }) {
                    if detailScrolls {
                        ScrollView(.vertical) {
                            detail(item).padding(.horizontal, 20).padding(.bottom, 20)
                        }
                        .id(item.id)
                    } else {
                        detail(item).id(item.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .keys { key in
            switch key {
            case Key.down: step(1)
            case Key.up: step(-1)
            default: return false
            }
            return true
        }
        .onAppear { if selected == nil || !items.contains(where: { $0.id == selected }) { selected = items.first?.id } }
        .onChange(of: items.map(\.id)) { _, ids in if selected == nil || !ids.contains(selected!) { selected = ids.first } }
    }

    private func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        let i = items.firstIndex { $0.id == selected } ?? 0
        selected = items[min(items.count - 1, max(0, i + delta))].id
    }
}

extension ListAndDetail where Top == EmptyView {
    init(items: [Item], selected: Binding<UUID?>, @ViewBuilder row: @escaping (Item) -> Row,
         @ViewBuilder detail: @escaping (Item) -> Detail, @ViewBuilder footer: @escaping () -> Footer) {
        self.init(items: items, selected: selected, top: { EmptyView() }, row: row, detail: detail, footer: footer)
    }
}

/// Keys for this window, whatever has focus: SwiftUI's `onKeyPress` only reaches a view that can
/// take focus, and without Full Keyboard Access a grid or an overlay never does. Leaves typing in
/// a field alone (except Esc).
private struct KeyMonitor: ViewModifier {
    final class Box { var handle: (UInt16) -> Bool = { _ in false } }
    let handle: (UInt16) -> Bool
    @State private var box = Box()
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        let _ = { box.handle = handle }()
        content
            .onAppear {
                let box = box
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.window?.title == "Your Data",
                          event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                          event.keyCode == 53 || !(event.window?.firstResponder is NSText) else { return event }
                    return box.handle(event.keyCode) ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

private enum Key {
    static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126, escape: UInt16 = 53
}

private extension View {
    func keys(_ handle: @escaping (UInt16) -> Bool) -> some View { modifier(KeyMonitor(handle: handle)) }
}

/// The app's own Liquid Glass (the chat window's dark glass bottle, not SwiftUI's frosted blur),
/// at the level picked in Appearance, behind something small that floats over the content.
private struct GlassBacking: View {
    var radius: CGFloat
    var minShade: CGFloat = 0.6
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        TrayGlass(look: DynamicGlass.Look(amount: settings.glassAmount), glass: settings.usesGlass, radius: radius, minShade: minShade)
    }
}

private extension View {
    /// On a piece of the app's glass, drawn in white as everything on it is.
    func onGlass(radius: CGFloat, minShade: CGFloat = 0.6) -> some View {
        self.foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .background(GlassBacking(radius: radius, minShade: minShade))
    }
}

/// A search field, as Settings' sidebar draws its own.
private struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: focused ? 1.5 : 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

/// "Delete…" with a confirmation that says what goes.
private struct ConfirmButton: View {
    let title: String
    let question: String
    var symbol = "trash"
    let action: () -> Void
    @State private var asking = false

    var body: some View {
        Button { asking = true } label: { Label(title, systemImage: symbol) }
            .buttonStyle(.capsule)
            .confirmationDialog(question, isPresented: $asking) {
                Button("Delete", role: .destructive, action: action)
            } message: {
                Text("This can't be undone.")
            }
    }
}

// MARK: - Recall

/// Pictures opened for the grid, kept while the window's open (emptied when it closes). Bounded by
/// their decoded size: 600 of them by count was over half a GB of screenshots.
private final class PictureCache: @unchecked Sendable {
    static let shared = PictureCache()
    private let cache = NSCache<NSString, NSImage>()
    /// About seventy 600 px captures: several screens of the grid either way of where you are.
    init() { cache.totalCostLimit = 64 << 20 }
    func get(_ key: String) -> NSImage? { cache.object(forKey: key as NSString) }
    func set(_ key: String, _ image: NSImage, pixels: Int) { cache.setObject(image, forKey: key as NSString, cost: pixels * 4) }
    func removeAll() { cache.removeAllObjects() }
}

private struct RecallBrowser: View {
    let onChange: () -> Void
    @State private var days: [(day: Date, count: Int)] = []
    @State private var day: Date?
    @State private var entries: [RecallStore.Entry] = []
    @State private var app: String?
    @State private var viewing: Int64?
    @State private var loaded = false
    @State private var asking: Ask?

    private enum Ask: Identifiable { case day, all; var id: Self { self } }

    /// Captures of the app picked (all of them, without one), newest first.
    private var shown: [RecallStore.Entry] {
        guard let app else { return entries }
        return entries.filter { key($0) == app }
    }

    /// The hours that have captures, newest first, each with its captures.
    private var hours: [(hour: Date, items: [RecallStore.Entry])] {
        let calendar = Calendar.current
        var out: [(hour: Date, items: [RecallStore.Entry])] = []
        for entry in shown {
            let hour = calendar.dateInterval(of: .hour, for: entry.time)?.start ?? entry.time
            if out.last?.hour == hour { out[out.count - 1].items.append(entry) } else { out.append((hour, [entry])) }
        }
        return out
    }

    private func key(_ entry: RecallStore.Entry) -> String { entry.bundleID ?? entry.appName ?? "?" }

    var body: some View {
        Group {
            if loaded && days.isEmpty {
                EmptyNote(section: .recall, text: "Recall hasn't kept anything")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 12) {
                        DayStrip(days: days, day: $day)
                        Spacer(minLength: 0)
                        Menu {
                            if day != nil { Button("Delete This Day…") { asking = .day } }
                            Button("Delete Everything Recall Kept…") { asking = .all }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .menuStyle(.button)
                        .buttonStyle(.capsule)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                    if !entries.isEmpty {
                        DayRibbon(entries: entries, app: app, key: key) { viewing = $0.id }
                        AppChips(entries: entries, app: $app, key: key)
                    }
                    grid
                }
                .padding(.horizontal, 20)
            }
        }
        .overlay {
            if viewing != nil {
                RecallViewer(entries: shown, id: $viewing) { entry in
                    let list = shown
                    if let i = list.firstIndex(of: entry) {
                        viewing = list.indices.contains(i + 1) ? list[i + 1].id : (i > 0 ? list[i - 1].id : nil)
                    }
                    entries.removeAll { $0.id == entry.id }
                    let id = entry.id
                    Task.detached { RecallStore.shared.forget(id: id) }
                    onChange()
                }
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: viewing != nil)
        .confirmationDialog(asking == .all ? "Delete everything Recall has kept?" : "Delete this day's captures?",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { ask in
            Button("Delete", role: .destructive) {
                switch ask {
                case .day: if let day { deleteDay(day) }
                case .all:
                    Recall.shared.forgetAll()
                    days = []; entries = []; viewing = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { onChange() }
                }
            }
        } message: { _ in
            Text("This can't be undone.")
        }
        .task { await loadDays() }
        .onChange(of: day) { _, _ in Task { await loadEntries() } }
    }

    private var grid: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                ForEach(hours, id: \.hour) { group in
                    Section {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 14)], spacing: 14) {
                            ForEach(group.items) { entry in
                                Button { viewing = entry.id } label: { RecallTile(entry: entry) }
                                    .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        // The hour stays on a pill of glass while its captures scroll under it.
                        HStack {
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                // "19:00" (or "7 PM"), never a bare "19", which reads as a count.
                                Text(group.hour.formatted(date: .omitted, time: .shortened))
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                Text(DataSection.recall.counted(group.items.count))
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .onGlass(radius: 14)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.automatic)
        // Under the pinned hour, tiles fade out rather than being cut off.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 6)
                Color.black
            }
        }
    }

    private func loadDays() async {
        let found = await Task.detached { RecallStore.shared.days() }.value
        days = found
        loaded = true
        if day == nil || !found.contains(where: { $0.day == day }) { day = found.first?.day }
        await loadEntries()
    }

    private func loadEntries() async {
        guard let day else { entries = []; return }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
        entries = await Task.detached { RecallStore.shared.entries(from: day, to: end) }.value
        viewing = nil
        if let app, !entries.contains(where: { key($0) == app }) { self.app = nil }
    }

    private func deleteDay(_ day: Date) {
        let ids = entries.map(\.id)
        entries = []
        viewing = nil
        Task.detached {
            for id in ids { RecallStore.shared.forget(id: id) }
            await loadDays()
            await MainActor.run { onChange() }
        }
    }
}

/// The days Recall has, as a row of calendar leaves: the weekday over the date.
private struct DayStrip: View {
    let days: [(day: Date, count: Int)]
    @Binding var day: Date?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(days, id: \.day) { d in
                    let picked = d.day == day
                    Button { day = d.day } label: {
                        VStack(spacing: 0) {
                            Text(weekday(d.day))
                                .font(.system(size: 10, weight: .bold))
                                .tracking(0.4)
                                .foregroundStyle(picked ? Color.white.opacity(0.85) : .secondary)
                            Text(d.day.formatted(.dateTime.day()))
                                .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(picked ? Color.white : .primary)
                        }
                        .frame(width: 46, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(picked ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(cardFill)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(d.day.formatted(date: .complete, time: .omitted)): \(DataSection.recall.counted(d.count))")
                }
            }
        }
        .frame(height: 44)
    }

    private func weekday(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "TODAY" }
        return date.formatted(.dateTime.weekday(.abbreviated)).uppercased()
    }
}

/// The day as a ribbon of the apps you had in front of you: captures of one app close together
/// make one stretch, in that app's colour, with its icon riding on it when there's room. With an
/// app picked, the others fade back. Hover a stretch for what and when; click to open the capture
/// under the pointer.
private struct DayRibbon: View {
    let entries: [RecallStore.Entry]
    let app: String?
    let key: (RecallStore.Entry) -> String
    let open: (RecallStore.Entry) -> Void
    @State private var hover: CGFloat?

    private static let track: CGFloat = 34, bar: CGFloat = 22, inset: CGFloat = 6

    /// One app, uninterrupted.
    struct Run: Identifiable {
        let id: Int
        let key: String
        let bundleID: String?
        let appName: String?
        var start: Date
        var end: Date
        var items: [RecallStore.Entry]
    }

    /// From just before the first capture to just after the last, on round marks: ten minutes
    /// apart for a short stretch, up to three hours for a whole day.
    private var span: (start: Date, end: Date, step: TimeInterval) {
        let times = entries.map(\.time.timeIntervalSinceReferenceDate)
        let first = times.min() ?? 0, last = times.max() ?? 0
        let length = max(last - first, 20 * 60)
        let step: TimeInterval = length <= 3600 ? 600 : length <= 3 * 3600 ? 1800 : length <= 8 * 3600 ? 3600 : length <= 14 * 3600 ? 7200 : 10800
        // Marks fall on the local clock's round times.
        let zone = TimeInterval(TimeZone.current.secondsFromGMT())
        let start = ((first + zone) / step).rounded(.down) * step - zone
        var end = ((last + zone) / step).rounded(.up) * step - zone
        if end - start < 3 * step { end = start + 3 * step }
        return (Date(timeIntervalSinceReferenceDate: start), Date(timeIntervalSinceReferenceDate: end), step)
    }

    /// Captures of the same app, each within a short gap of the last (longer for a longer day, so
    /// a whole day doesn't break into slivers).
    private func runs(_ span: (start: Date, end: Date, step: TimeInterval)) -> [Run] {
        let gap = max(120, span.end.timeIntervalSince(span.start) * 0.012)
        var out: [Run] = []
        for entry in entries.sorted(by: { $0.time < $1.time }) {
            if var last = out.last, last.key == key(entry), entry.time.timeIntervalSince(last.end) <= gap {
                last.end = entry.time
                last.items.append(entry)
                out[out.count - 1] = last
            } else {
                out.append(Run(id: out.count, key: key(entry), bundleID: entry.bundleID, appName: entry.appName,
                               start: entry.time, end: entry.time, items: [entry]))
            }
        }
        return out
    }

    var body: some View {
        let span = span
        let total = span.end.timeIntervalSince(span.start)
        let runs = runs(span)
        let tints = Dictionary(runs.map { ($0.key, $0.bundleID) }, uniquingKeysWith: { a, _ in a }).mapValues { AppTint.of($0) }
        let marks = (0...Int((total / span.step).rounded())).map { span.start.addingTimeInterval(Double($0) * span.step) }
        GeometryReader { geo in
            let usable = geo.size.width - Self.inset * 2
            let x = { (t: Date) -> CGFloat in Self.inset + CGFloat(t.timeIntervalSince(span.start) / total) * usable }
            let rect = { (run: Run) -> CGRect in
                let w = max(6, x(run.end) - x(run.start))
                let left = min(max(Self.inset, x(run.start)), Self.inset + usable - w)
                return CGRect(x: left, y: (Self.track - Self.bar) / 2, width: w, height: Self.bar)
            }
            let lit: Run? = hover.flatMap { h in
                runs.first { rect($0).insetBy(dx: -1.5, dy: 0).contains(CGPoint(x: h, y: Self.track / 2)) }
                    ?? runs.min { abs(rect($0).midX - h) < abs(rect($1).midX - h) }.flatMap { abs(rect($0).midX - h) < 14 ? $0 : nil }
            }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardFill)
                    .frame(height: Self.track)
                // Shapes, not a Canvas (see `Graph`).
                ZStack(alignment: .topLeading) {
                    // A faint line at each mark, so a stretch reads against the clock.
                    let ticks = marks.dropFirst().dropLast().map { CGRect(x: x($0) - 0.5, y: 7, width: 1, height: Self.track - 14) }
                    Graph { _ in
                        var path = Path()
                        ticks.forEach { path.addRect($0) }
                        return path
                    }
                    .fill(Color.primary.opacity(0.08))
                    ForEach(runs) { run in
                        let dim = app != nil && run.key != app
                        let on = run.id == lit?.id
                        // A hairline apart from the stretch beside it.
                        let base = rect(run).width > 8 ? rect(run).insetBy(dx: 0.75, dy: 0) : rect(run)
                        let r = on ? base.insetBy(dx: -1, dy: -3) : base
                        let tint = tints[run.key] ?? .gray
                        // A real RoundedRectangle, placed: a gradient in a custom path is drawn by
                        // SwiftUI's GPU renderer (see `Graph`), one in its own shapes isn't.
                        let shape = RoundedRectangle(cornerRadius: min(7, r.width / 2), style: .continuous)
                        ZStack {
                            // Lit from above, as the sidebar's icon squares are.
                            shape.fill(LinearGradient(colors: [tint.opacity(dim ? 0.2 : 1), tint.opacity(dim ? 0.12 : 0.72)],
                                                      startPoint: .top, endPoint: .bottom))
                            if !dim {
                                shape.stroke(.white.opacity(on ? 0.85 : 0.2), lineWidth: on ? 1.5 : 0.5)
                            }
                        }
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                    }
                }
                .frame(height: Self.track)
                // The app's icon rides on any stretch wide enough to hold it.
                ForEach(runs.filter { rect($0).width >= 26 && (app == nil || $0.key == app) }) { run in
                    BundleIcon(bundleID: run.bundleID, size: 15)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                        .position(x: rect(run).minX + 12.5, y: Self.track / 2)
                }
                .allowsHitTesting(false)
                labels(marks, width: geo.size.width, x: x)
                    .offset(y: Self.track + 4)
                if let lit { tooltip(lit, at: rect(lit), width: geo.size.width) }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase, p.y <= Self.track + 4 { hover = p.x } else { hover = nil }
            }
            .onTapGesture {
                guard let lit, let h = hover else { return }
                open(lit.items.min { abs(x($0.time) - h) < abs(x($1.time) - h) } ?? lit.items[0])
            }
            .animation(.easeOut(duration: 0.12), value: lit?.id)
        }
        .frame(height: Self.track + 18)
        .zIndex(1)
    }

    /// What the stretch was, on a pill of glass over whatever's under it.
    private func tooltip(_ run: Run, at r: CGRect, width: CGFloat) -> some View {
        let when = run.items.count == 1
            ? run.start.formatted(date: .omitted, time: .shortened)
            : "\(run.start.formatted(date: .omitted, time: .shortened))–\(run.end.formatted(date: .omitted, time: .shortened))"
        let right = r.midX > width / 2
        return HStack(spacing: 6) {
            BundleIcon(bundleID: run.bundleID, size: 16)
            Text(run.appName ?? "Unknown").font(.system(size: 11.5, weight: .semibold))
            Text(when).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.65))
            Text(DataSection.recall.counted(run.items.count)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .onGlass(radius: 14, minShade: 0.75)
        .fixedSize()
        .frame(width: min(380, width), alignment: right ? .trailing : .leading)
        .offset(x: right ? min(width, r.maxX + 8) - min(380, width) : max(0, r.minX - 8), y: Self.track + 4)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func labels(_ marks: [Date], width: CGFloat, x: @escaping (Date) -> CGFloat) -> some View {
        return ZStack(alignment: .topLeading) {
            ForEach(marks, id: \.self) { mark in
                let at = x(mark)
                Text(mark.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .frame(width: 40, alignment: at < 20 ? .leading : at > width - 20 ? .trailing : .center)
                    .offset(x: min(max(at - 20, 0), width - 40))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Every app the day has, most captures first, with its icon and its colour when picked.
private struct AppChips: View {
    let entries: [RecallStore.Entry]
    @Binding var app: String?
    let key: (RecallStore.Entry) -> String

    var body: some View {
        let groups = Dictionary(grouping: entries, by: key).sorted { $0.value.count > $1.value.count }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(picked: app == nil, tint: .accentColor) { app = nil } label: {
                    Text("All").font(.system(size: 11.5, weight: .semibold))
                    Text("\(entries.count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.key) { group in
                    let first = group.value[0]
                    chip(picked: app == group.key, tint: AppTint.of(first.bundleID)) { app = app == group.key ? nil : group.key } label: {
                        BundleIcon(bundleID: first.bundleID, size: 15)
                        Text(first.appName ?? "Unknown").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        Text("\(group.value.count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func chip<L: View>(picked: Bool, tint: Color, action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { label() }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule().fill(picked ? tint.opacity(0.24) : Color.primary.opacity(0.06)))
                .overlay(Capsule().strokeBorder(picked ? tint.opacity(0.7) : .clear, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct RecallTile: View {
    let entry: RecallStore.Entry
    @State private var image: NSImage?
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else if entry.thumb == nil {
                    Image(systemName: "text.alignleft").font(.title2).foregroundStyle(.tertiary)
                }
            }
            .overlay(alignment: .bottom) {
                // The words sit on a shade of the picture, the app's colour along the very bottom.
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        BundleIcon(bundleID: entry.bundleID, size: 16)
                        Text(entry.title?.isEmpty == false ? entry.title! : (entry.appName ?? "Window"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(entry.time.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.top, 18)
                    .padding(.bottom, 7)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                    Rectangle().fill(AppTint.of(entry.bundleID)).frame(height: 2.5)
                }
            }
            .background(Color.primary.opacity(0.06))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(hovering ? 0.3 : 0.08), lineWidth: 1))
            .shadow(color: .black.opacity(hovering ? 0.3 : 0.12), radius: hovering ? 10 : 3, y: hovering ? 5 : 1)
            .scaleEffect(hovering ? 1.015 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .contentShape(shape)
            .task(id: entry.id) {
                guard let thumb = entry.thumb else { return }
                if let cached = PictureCache.shared.get(thumb) { image = cached; return }
                let loaded = await Task.detached(priority: .userInitiated) { RecallStore.picture(thumb, maxPixels: 600) }.value
                if let loaded {
                    let ns = NSImage(cgImage: loaded, size: NSSize(width: loaded.width, height: loaded.height))
                    PictureCache.shared.set(thumb, ns, pixels: loaded.width * loaded.height)
                    image = ns
                }
            }
    }
}

/// One capture, big, over the grid: the picture, and beside it what it was and the text it read.
/// ← and → step through the day (left is earlier), Esc or a click outside closes it.
private struct RecallViewer: View {
    let entries: [RecallStore.Entry]
    @Binding var id: Int64?
    let onDelete: (RecallStore.Entry) -> Void
    @State private var image: NSImage?
    @State private var text = ""
    @State private var copied = false

    private var index: Int? { entries.firstIndex { $0.id == id } }

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.72))
                .background(.ultraThinMaterial)
                .onTapGesture { id = nil }
            if let index {
                let entry = entries[index]
                HStack(spacing: 0) {
                    picture(entry, index: index)
                    panel(entry)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .keys { key in
            switch key {
            case Key.left: step(1)
            case Key.right: step(-1)
            case Key.escape: id = nil
            default: return false
            }
            return true
        }
        .task(id: id) { await load() }
    }

    private func picture(_ entry: RecallStore.Entry, index: Int) -> some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
            } else if entry.thumb == nil {
                Image(systemName: "text.alignleft").font(.system(size: 40)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .leading) {
            arrow("chevron.left", enabled: index + 1 < entries.count, help: "Earlier (←)") { step(1) }.padding(.leading, 10)
        }
        .overlay(alignment: .trailing) {
            arrow("chevron.right", enabled: index > 0, help: "Later (→)") { step(-1) }.padding(.trailing, 10)
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 6) {
                Text(entry.time.formatted(date: .omitted, time: .shortened)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                Text("\(entries.count - index) of \(entries.count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 11)
            .frame(height: 26)
            .onGlass(radius: 13, minShade: 0.5)
            .padding(.bottom, 12)
        }
    }

    private func arrow(_ symbol: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
        }
        .buttonStyle(NotchIconButtonStyle(size: 36))
        // Over the picture's edge: a drop of glass, the picture bending under it.
        .onGlass(radius: 18, minShade: 0.45)
        .opacity(enabled ? 1 : 0.25)
        .disabled(!enabled)
        .named(help)
    }

    private func panel(_ entry: RecallStore.Entry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                BundleIcon(bundleID: entry.bundleID, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.appName ?? "Unknown app").font(.system(size: 14, weight: .semibold))
                    Text(entry.time.formatted(date: .abbreviated, time: .standard))
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
                Button { id = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(NotchIconButtonStyle(size: 26))
                    .named("Close (Esc)")
            }
            Rectangle().fill(AppTint.of(entry.bundleID)).frame(height: 2).clipShape(Capsule())
            if let title = entry.title, !title.isEmpty {
                Text(title).font(.system(size: 13, weight: .medium)).textSelection(.enabled)
            }
            if let location = entry.location, !location.isEmpty {
                if let url = URL(string: location), url.scheme?.hasPrefix("http") == true {
                    Link(destination: url) {
                        Label(url.host() ?? location, systemImage: "safari").lineLimit(1)
                    }
                    .font(.system(size: 11.5))
                    .help(location)
                } else {
                    Text(location).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(3).textSelection(.enabled)
                }
            }
            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                } label: { Label(copied ? "Copied" : "Copy Text", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .disabled(text.isEmpty)
                Button { onDelete(entry) } label: { Label("Delete", systemImage: "trash") }
            }
            .buttonStyle(.capsule)
            if !text.isEmpty {
                Text("TEXT IT READ")
                    .font(.system(size: 10, weight: .semibold)).tracking(0.6)
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.top, 4)
                ScrollView(.vertical) {
                    Text(text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.78))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(width: 290)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Rectangle().fill(.white.opacity(0.05)))
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.08)).frame(width: 1) }
    }

    private func step(_ delta: Int) {
        guard let index else { return }
        let next = index + delta
        guard entries.indices.contains(next) else { return }
        id = entries[next].id
    }

    private func load() async {
        guard let index else { return }
        let entry = entries[index]
        copied = false
        // The grid's picture at once, the sharp one when it's opened.
        image = entry.thumb.flatMap { PictureCache.shared.get($0) }
        text = ""
        let id = entry.id
        async let words = Task.detached { RecallStore.shared.text(of: id) }.value
        if let thumb = entry.thumb,
           let big = await Task.detached(priority: .userInitiated, operation: { RecallStore.picture(thumb, maxPixels: 2000) }).value,
           self.id == id {
            image = NSImage(cgImage: big, size: NSSize(width: big.width, height: big.height))
        }
        let read = String(await words.prefix(20_000))
        if self.id == id { text = read }
    }
}

// MARK: - Calls

private struct CallsBrowser: View {
    let onChange: () -> Void
    @ObservedObject private var calls = MeetingAssistant.shared
    @ObservedObject private var player = MeetingPlayer.shared
    @State private var selected: UUID?

    /// You in the accent colour; the other side's voices each their own.
    private static let voices: [Color] = [.orange, .pink, .teal, .purple, .yellow]

    var body: some View {
        if calls.meetings.isEmpty {
            EmptyNote(section: .calls, text: "No calls kept")
        } else {
            ListAndDetail(items: calls.meetings, selected: $selected) { m in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(m.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        if player.meeting == m.id && player.playing {
                            Image(systemName: "speaker.wave.2.fill").font(.system(size: 9)).foregroundStyle(Color.accentColor)
                        }
                    }
                    Text("\(m.when) · \(m.minutes) min").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            } detail: { m in
                callDetail(m)
            } footer: {
                ConfirmButton(title: "Delete All…", question: "Delete every call, its transcript and sound?") {
                    player.stop()
                    for m in calls.meetings { calls.delete(m.id) }
                    selected = nil
                    onChange()
                }
            }
        }
    }

    private func callDetail(_ m: MeetingAssistant.Meeting) -> some View {
        let here = player.meeting == m.id
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    if calls.hasTracks(m.id) {
                        Button { player.toggle(m.id) } label: {
                            Image(systemName: here && player.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(DataSection.calls.tint.gradient)
                                    .shadow(color: DataSection.calls.tint.opacity(0.4), radius: 6, y: 2))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .named(here && player.playing ? "Pause" : "Play the call")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.title).font(.system(size: 16, weight: .semibold)).textSelection(.enabled)
                        Text("\(m.when) · \(m.minutes) min · \(m.app)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button { calls.showNotes(m.id) } label: { Label("Notes", systemImage: "note.text") }
                    ConfirmButton(title: "Delete", question: "Delete this call, its transcript and sound?") {
                        if here { player.stop() }
                        calls.delete(m.id)
                        selected = nil
                        onChange()
                    }
                }
                if here, player.duration > 0 {
                    HStack(spacing: 8) {
                        Text(clock(player.position)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(NotchControl.track)
                                Capsule().fill(DataSection.calls.tint)
                                    .frame(width: max(4, geo.size.width * min(1, player.position / player.duration)))
                            }
                            .contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .local) { p in
                                player.play(m.id, from: Double(p.x / max(1, geo.size.width)) * player.duration)
                            }
                        }
                        .frame(height: 4)
                        Text(clock(player.duration)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.capsule)
            .card()

            if let notes = m.notes, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    BlockLabel(text: "Notes")
                    Text(markdown(notes)).font(.system(size: 12.5)).lineSpacing(2).textSelection(.enabled).card()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                BlockLabel(text: calls.hasTracks(m.id) ? "Transcript · click a line to hear it" : "Transcript")
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(m.lines) { line in transcriptLine(line, in: m, here: here) }
                }
                .card(padding: 8)
            }
        }
    }

    private func transcriptLine(_ line: LiveCaptions.Line, in m: MeetingAssistant.Meeting, here: Bool) -> some View {
        let speaking = here && line.offset.map { start in
            player.position >= start && player.position < (line.end ?? start + 4)
        } == true
        let color: Color = line.speaker == .you ? .accentColor : Self.voices[((line.voice ?? 1) - 1) % Self.voices.count]
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(m.inPerson == true ? "" : m.label(line))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 74, alignment: .trailing)
                .lineLimit(1)
            Text(line.text)
                .font(.system(size: 12.5))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let offset = line.offset {
                Text(clock(offset)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(speaking ? color.opacity(0.14) : .clear))
        .contentShape(Rectangle())
        .onTapGesture {
            if let offset = line.offset, calls.hasTracks(m.id) { player.play(m.id, from: offset) }
        }
    }

    private func clock(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Clipboard

private struct ClipboardBrowser: View {
    let onChange: () -> Void
    @ObservedObject private var clipboard = ClipboardHistory.shared
    @State private var selected: UUID?
    @State private var copied: UUID?

    var body: some View {
        if clipboard.clips.isEmpty {
            EmptyNote(section: .clipboard, text: "Clipboard history is empty")
        } else {
            ListAndDetail(items: clipboard.clips, selected: $selected) { clip in
                HStack(spacing: 9) {
                    kindIcon(clip)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clip.title.isEmpty ? "(empty)" : clip.title.replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Text(clip.date.formatted(.relative(presentation: .named)))
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 9.5)).foregroundStyle(.orange) }
                }
            } detail: { clip in
                clipDetail(clip)
            } footer: {
                ConfirmButton(title: "Delete All…", question: "Delete clipboard history? Pinned items stay.") {
                    clipboard.clear()
                    selected = nil
                    onChange()
                }
            }
        }
    }

    /// What kind of thing it is, with the app it came from on the corner.
    private func kindIcon(_ clip: ClipboardHistory.Clip) -> some View {
        let symbol = switch clip.kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .files: "doc"
        }
        return Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(cardFill))
            .overlay(alignment: .bottomTrailing) {
                if clip.sourceBundleID != nil { BundleIcon(bundleID: clip.sourceBundleID, size: 14).offset(x: 4, y: 4) }
            }
    }

    private func appName(_ bundleID: String?) -> String? {
        guard let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func clipDetail(_ clip: ClipboardHistory.Clip) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BundleIcon(bundleID: clip.sourceBundleID, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(appName(clip.sourceBundleID).map { "From \($0)" } ?? "Copied")
                        .font(.system(size: 14, weight: .semibold))
                    Text(clip.date.formatted(date: .abbreviated, time: .standard))
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    clipboard.copy(clip)
                    copied = clip.id
                } label: { Label(copied == clip.id ? "Copied" : "Copy", systemImage: copied == clip.id ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(.capsuleProminent)
                Button {
                    clipboard.delete(clip)
                    selected = nil
                    onChange()
                } label: { Label("Delete", systemImage: "trash") }
                    .buttonStyle(.capsule)
            }
            switch clip.kind {
            case .image:
                if let image = clipboard.image(for: clip) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .background(Checkerboard())
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .frame(maxHeight: 520)
                        .frame(maxWidth: .infinity)
                        .card(padding: 10)
                    Text("\(Int(image.size.width)) × \(Int(image.size.height))")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
            case .files:
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(clip.filePaths ?? [], id: \.self) { path in
                        HStack(spacing: 9) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 0) {
                                Text((path as NSString).lastPathComponent).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                Text((path as NSString).deletingLastPathComponent)
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            if FileManager.default.fileExists(atPath: path) {
                                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
                                    Image(systemName: "magnifyingglass")
                                }
                                .buttonStyle(.borderless)
                                .named("Show in Finder")
                            } else {
                                Text("Gone").font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                .card(padding: 10)
            case .text, .link:
                let text = clip.text ?? ""
                VStack(alignment: .leading, spacing: 8) {
                    if clip.kind == .link, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme != nil {
                        Link(destination: url) { Label(url.host() ?? text, systemImage: "safari") }.font(.system(size: 12.5, weight: .medium))
                    }
                    Text(text)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .lineSpacing(2)
                        .card()
                    Text("\(text.count.formatted()) characters · \(text.split(whereSeparator: \.isWhitespace).count.formatted()) words")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The grey and white squares behind a picture with see-through parts.
private struct Checkerboard: View {
    // A shape, not a Canvas (see `Graph`).
    var body: some View {
        Color(white: 0.85).overlay {
            Graph { r in
                let cell: CGFloat = 8
                var path = Path()
                for row in 0..<Int(r.height / cell) + 1 {
                    for col in 0..<Int(r.width / cell) + 1 where (row + col) % 2 == 0 {
                        path.addRect(CGRect(x: CGFloat(col) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                    }
                }
                return path
            }
            .fill(Color(white: 0.72))
        }
        .clipped()
    }
}

// MARK: - Chats

private struct ChatsBrowser: View {
    let onChange: () -> Void
    @ObservedObject private var chats = ChatStore.shared
    @State private var selected: UUID?
    @State private var query = ""

    private var words: [Substring] { query.lowercased().split(whereSeparator: \.isWhitespace) }

    /// Chats with every word searched for somewhere in them.
    private var found: [ChatStore.Saved] {
        guard !words.isEmpty else { return chats.history }
        return chats.history.filter { chat in
            let all = (chat.title + "\n" + chat.lines.map(\.text).joined(separator: "\n")).lowercased()
            return words.allSatisfy { all.contains($0) }
        }
    }

    var body: some View {
        if chats.history.isEmpty {
            EmptyNote(section: .chats, text: "No saved chats")
        } else {
            ListAndDetail(items: found, selected: $selected, detailScrolls: false) {
                SearchField(text: $query, prompt: "Search chats")
            } row: { chat in
                row(chat)
            } detail: { chat in
                ConversationPanel(chat: chat, highlight: words.first.map(String.init)) {
                    chats.delete(chat)
                    selected = nil
                    onChange()
                }
            } footer: {
                ConfirmButton(title: "Delete All…", question: "Delete every saved chat?") {
                    chats.clearHistory()
                    selected = nil
                    onChange()
                }
            }
        }
    }

    private func row(_ chat: ChatStore.Saved) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Who started it, as Messages leads with a face: here, the blue of your question.
            Image(systemName: chat.isGuide ? "cursorarrow.rays" : "bubble.left.and.text.bubble.right.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(messageGradient))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(chat.title.isEmpty ? "Untitled" : chat.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(short(chat.updated)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary)
                }
                Text(snippet(chat))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    /// Today's time, a weekday this week, a date before that: as Messages' list has it.
    private func short(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let week = calendar.date(byAdding: .day, value: -6, to: Date()), date > week { return date.formatted(.dateTime.weekday(.wide)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// The first answer, or with a search, the words around the first match.
    private func snippet(_ chat: ChatStore.Saved) -> String {
        let flat = { (t: String) in t.replacingOccurrences(of: "\n", with: " ") }
        if let word = words.first, let line = chat.lines.first(where: { $0.text.lowercased().contains(word) }) {
            return RecallStore.snippet(flat(line.text), terms: [String(word)], words: 16)
        }
        return flat(chat.lines.first(where: { !$0.user })?.text ?? "")
    }
}

/// A kept conversation, drawn as the chat window draws one (the same glass, bubbles, answers and
/// sources), with its field at the bottom: what you type there carries the chat on in the window.
private struct ConversationPanel: View {
    let chat: ChatStore.Saved
    /// A word searched for: the first message with it is scrolled to and marked.
    let highlight: String?
    let onDelete: () -> Void
    @EnvironmentObject private var settings: AppSettings
    @State private var draft = ""
    @State private var asking = false
    @State private var copied = false
    @FocusState private var focused: Bool

    // The chat window's geometry, so the corners nest the same way.
    private let button: CGFloat = 26
    private let inset: CGFloat = 4
    private let gutter: CGFloat = 10
    private var fieldRadius: CGFloat { button / 2 + inset }
    private var radius: CGFloat { fieldRadius + gutter }

    private var match: Int? {
        guard let highlight else { return nil }
        return chat.lines.firstIndex { $0.text.lowercased().contains(highlight) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            messages
            input
        }
        .background(GlassBacking(radius: radius, minShade: 0.84))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .confirmationDialog("Delete this chat?", isPresented: $asking) {
            Button("Delete", role: .destructive, action: onDelete)
        } message: {
            Text("This can't be undone.")
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            Button(action: copyAll) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 10.5, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(NotchIconButtonStyle(size: button))
            .named("Copy this chat")
            Button(action: continueInWindow) { Image(systemName: "macwindow.badge.plus").font(.system(size: 11, weight: .medium)) }
                .buttonStyle(NotchIconButtonStyle(size: button))
                .named("Open in the chat window")
            Button { asking = true } label: { Image(systemName: "trash").font(.system(size: 10.5, weight: .medium)) }
                .buttonStyle(NotchIconButtonStyle(size: button))
                .named("Delete this chat")
        }
        .overlay {
            // Centred on the panel, clear of the buttons on the right (and as far from the left).
            VStack(spacing: 1) {
                Text(chat.title.isEmpty ? "Untitled" : chat.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(chat.updated.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
            }
            .lineLimit(1)
            .padding(.horizontal, button * 3 + 14)
            .allowsHitTesting(false)
        }
        .foregroundStyle(.white.opacity(0.7))
        .padding(.horizontal, gutter)
        .padding(.top, gutter)
        .padding(.bottom, 6)
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(chat.lines.enumerated()), id: \.offset) { i, line in
                        message(line, marked: i == match).id(i)
                    }
                }
                .padding(.horizontal, gutter + inset)
                .padding(.top, 14)
                .padding(.bottom, 16)
            }
            // Messages melt away under the header and the field, as in the window.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                }
            }
            .onAppear { if let match { proxy.scrollTo(match, anchor: .center) } }
            .onChange(of: match) { _, m in if let m { withAnimation { proxy.scrollTo(m, anchor: .center) } } }
        }
    }

    @ViewBuilder private func message(_ line: ChatStore.Saved.Line, marked: Bool) -> some View {
        if line.user {
            HStack {
                Spacer(minLength: 60)
                Text(line.text)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(messageGradient)
                            .shadow(color: messageBlue.opacity(0.3), radius: 8, y: 2)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(marked ? 0.9 : 0.28), .clear], startPoint: .top, endPoint: .center),
                                      lineWidth: marked ? 1.5 : 0.5))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                AnswerText(text: line.text, accent: messageBlue, uniform: true)
                    .textSelection(.enabled)
                if !line.sources.isEmpty { sources(line.sources) }
            }
            .padding(.trailing, 24)
            .padding(marked ? 8 : 0)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(marked ? messageBlue.opacity(0.14) : .clear))
            .padding(marked ? -8 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sources(_ list: [ChatStore.Saved.Line.Source]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(list.prefix(6).enumerated()), id: \.offset) { i, source in
                    let host = source.url.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? source.title
                    Button { NSWorkspace.shared.open(source.url) } label: {
                        HStack(spacing: 5) {
                            Favicon(host: host, size: 12) {
                                Text("\(i + 1)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                            }
                            Text(host).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(.white.opacity(0.08)))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help(source.title + "\n" + source.url.absoluteString)
                }
            }
        }
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The window's field: what's sent goes on in the chat window, this chat opened there first.
    private var input: some View {
        let shape = RoundedRectangle(cornerRadius: fieldRadius, style: .circular)
        return HStack(alignment: .bottom, spacing: 6) {
            TextField("Ask a follow-up in the chat window", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...4)
                .focused($focused)
                .onSubmit(send)
                .frame(minHeight: button, alignment: .leading)
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(canSend ? 1 : 0.45))
                    .frame(width: button, height: button)
                    .background {
                        Circle()
                            .fill(canSend ? AnyShapeStyle(messageGradient) : AnyShapeStyle(.white.opacity(0.1)))
                            .shadow(color: messageBlue.opacity(canSend ? 0.45 : 0), radius: 6, y: 1)
                    }
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send")
            .help("Send (↩), carrying on in the chat window")
        }
        .padding(.leading, 12)
        .padding([.trailing, .vertical], inset)
        .background(shape.fill(LinearGradient(colors: [.white.opacity(0.09), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)))
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(focused ? 0.24 : 0.16), .white.opacity(focused ? 0.1 : 0.05)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .background(shape.stroke(messageBlue.opacity(focused ? 0.35 : 0), lineWidth: 3).blur(radius: 3))
        .animation(.easeOut(duration: 0.18), value: focused)
        .padding([.horizontal, .bottom], gutter)
        .padding(.top, 6)
    }

    private func continueInWindow() {
        ChatStore.shared.open(chat)
        ChatWindow.shared.show()
    }

    private func send() {
        guard canSend else { return }
        let text = draft
        draft = ""
        continueInWindow()
        ChatStore.shared.send(text)
    }

    private func copyAll() {
        let text = chat.lines.map { ($0.user ? "> " : "") + $0.text }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
    }
}

// MARK: - Other files

private struct OtherFilesBrowser: View {
    struct Item: Identifiable {
        let name: String
        let bytes: Int64
        let sealed: Bool
        let folder: Bool
        var id: String { name }
    }

    @State private var items: [Item] = []

    /// What each file is for, in plain words.
    private static let purposes: [String: String] = [
        "tasks.json": "Your tasks",
        "scratchpad.txt": "The scratchpad",
        "screenshot-text.json": "Text read from your screenshots, so Search can find them",
        "ImageIndex.json": "Search index for your pictures (what's in them, not the pictures)",
        "agent-usage.json": "Coding agents' usage, for the limits on Home",
        "MobileCLIP": "Downloaded model that understands pictures (for Recall and picture search)",
        "Models": "Downloaded models (telling voices apart on calls)",
        "Shelf Files": "Files you put on the Shelf",
        "Shelf Clippings": "Text and links you put on the Shelf",
        "CLI": "The notch command-line tool's settings",
        "debug-token": "Developer tools' access token",
    ]

    var body: some View {
        let largest = max(1, items.map(\.bytes).max() ?? 1)
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.5)).frame(height: 1).padding(.leading, 44) }
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: DataBrowserModel.root.appendingPathComponent(item.name).path))
                            .resizable().frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Text(item.name).font(.system(size: 12.5, weight: .medium))
                                if item.sealed {
                                    Image(systemName: "lock.fill").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.green).help("Encrypted")
                                }
                            }
                            if let purpose = Self.purposes[item.name] {
                                Text(purpose).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            // How much of the room it takes, against the largest here.
                            Capsule().fill(Color.accentColor.opacity(0.6))
                                .frame(width: max(3, 160 * CGFloat(Double(item.bytes) / Double(largest))), height: 3)
                        }
                        Spacer(minLength: 8)
                        Text(DataBrowserModel.format(item.bytes))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([DataBrowserModel.root.appendingPathComponent(item.name)])
                        } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .named("Show in Finder")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .task {
            items = await Task.detached(priority: .utility) {
                let root = DataBrowserModel.root
                return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
                    .filter { !DataBrowserModel.known.contains($0) && !$0.hasPrefix(".") }
                    .map { name -> Item in
                        let url = root.appendingPathComponent(name)
                        var isDir: ObjCBool = false
                        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                        let head = isDir.boolValue ? Data() : ((try? FileHandle(forReadingFrom: url))?.readData(ofLength: 5) ?? Data())
                        return Item(name: name, bytes: DataBrowserModel.bytes(at: url), sealed: DataVault.isSealed(head), folder: isDir.boolValue)
                    }
                    .sorted { $0.bytes > $1.bytes }
            }.value
        }
    }
}
