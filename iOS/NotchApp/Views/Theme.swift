import NotchDesign
import NotchSync
import SwiftUI
import UIKit

/// NP's look, in one place. Taken from NotchApp on the Mac (black, type-led, colour only where
/// it means something: today red, "now" orange, done green) and from Droppy's iPhone app (one card,
/// one radius, one icon tile, everywhere). Light mode keeps the same structure on light surfaces.
///
/// Every tab is built from the same few pieces: a `PageTitle`, `Header`s over `Panel`s or
/// `RowGroup`s, `GlyphTile`s at the cards' corners, and `.pressable()` on anything you tap.
enum NP {
    static let radius: CGFloat = 22
    static let innerRadius: CGFloat = 14
    static let padding: CGFloat = 16
    static let gap: CGFloat = 12
    static let sectionGap: CGFloat = 28
    static let side: CGFloat = 20

    static let background = Color(dark: .black, light: UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1))
    static let panel = Color(dark: UIColor(white: 0.11, alpha: 1), light: .white)
    static let raised = Color(dark: UIColor(white: 0.17, alpha: 1), light: UIColor(red: 0.93, green: 0.93, blue: 0.95, alpha: 1))
    static let hairline = Color(dark: UIColor(white: 1, alpha: 0.1), light: UIColor(white: 0, alpha: 0.08))

    /// What explains: a line under a title, a time, a hint. The system's secondary grey in dark; in light a
    /// little deeper than it, which is only 3.4:1 on a white card.
    static let soft = Color(dark: .secondaryLabel.resolvedColor(with: .init(userInterfaceStyle: .dark)),
                            light: UIColor(red: 0.235, green: 0.235, blue: 0.263, alpha: 0.78))

    // The notch's meanings.
    static let today = Color(red: 1, green: 0.27, blue: 0.23)
    static let now = Color(red: 1, green: 0.62, blue: 0.2)
    static let calm = Color(red: 0.36, green: 0.80, blue: 0.45)

    // One colour per kind of thing, the same as the Mac's (its Tints.swift): media pink, links
    // blue, files cyan, the clipboard purple, notes yellow, timers orange, keeping awake teal,
    // the calendar red.
    static let music = Color.pink
    static let link = Color(red: 0.35, green: 0.65, blue: 1)
    static let files = Color.cyan
    static let clipboard = Color.purple
    static let chat = Color(red: 0.45, green: 0.5, blue: 0.95)
    static let awake = Color.teal
    static let timer = Color.orange
    /// Guide working on the Mac from the phone: the pink of its outline on the screen.
    static let guide = Color(red: 1, green: 0.22, blue: 0.55)
    static let note = Color(red: 1, green: 0.82, blue: 0.3)
    static let calendar = Color(red: 1, green: 0.4, blue: 0.4)
    /// Rain, in the weather (the Mac's headline and hourly chances).
    static let rain = Color(red: 0.45, green: 0.72, blue: 1)

    /// The title font every tab opens with: the notch calendar's heavy month.
    static let titleFont = Font.system(size: 38, weight: .heavy)
}

extension Color {
    init(dark: UIColor, light: UIColor) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

extension Color {
    /// The colour as words or a thin symbol. These hues are made for black, where they're used as they are; on
    /// a light page orange, green and cyan words are under 2.5:1, so there it's the same hue, darker, only as
    /// far as it takes to read (4.5:1) on the page, a card and a 15% tint of itself. A dark colour somebody
    /// picked (a navy calendar) is lifted on black the same way. Fills, dots and bars keep the plain colour.
    var ink: Color {
        Color(uiColor: UIColor { traits in
            let base = UIColor(self).resolvedColor(with: traits)
            return traits.userInterfaceStyle == .dark
                ? base.mixed(with: .white) { $0 >= 0.23 }
                : base.mixed(with: .black) { $0 <= 0.125 }
        })
    }

    /// Under a white symbol or word: itself, or deep enough for white to show on it (3:1) when it's a light one.
    var underWhite: Color {
        Color(uiColor: UIColor { UIColor(self).resolvedColor(with: $0).mixed(with: .black) { $0 <= 0.29 } })
    }
    /// The same with small words on it (4.5:1).
    var underWords: Color {
        Color(uiColor: UIColor { UIColor(self).resolvedColor(with: $0).mixed(with: .black) { $0 <= 0.18 } })
    }

    /// Black or white, whichever reads better on this colour over a card.
    func reading(_ scheme: ColorScheme) -> Color {
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let top = UIColor(self).resolvedColor(with: traits), card = UIColor(NP.panel).resolvedColor(with: traits)
        var alpha: CGFloat = 1
        top.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        let over = top.withAlphaComponent(1).blended(card, by: 1 - alpha)
        return over.luminance > 0.18 ? .black : .white
    }
}

private extension UIColor {
    /// How bright it looks, 0 to 1 (WCAG's relative luminance).
    var luminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: nil)
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? max(0, v) / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func blended(_ other: UIColor, by amount: CGFloat) -> UIColor {
        var a: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0), b: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        other.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        return UIColor(red: a.0 + (b.0 - a.0) * amount, green: a.1 + (b.1 - a.1) * amount, blue: a.2 + (b.2 - a.2) * amount, alpha: a.3)
    }

    /// Itself if it will do, else with as little of `other` in it as will.
    func mixed(with other: UIColor, until fine: (CGFloat) -> Bool) -> UIColor {
        for step in 0...25 {
            let c = blended(other, by: CGFloat(step) / 25)
            if fine(c.luminance) { return c }
        }
        return other
    }
}

// MARK: - Page structure

/// The top of every tab: a heavy title (the month on Today, the Mac's name on Mac), a line under
/// it, and whatever belongs on the right.
struct PageTitle<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(NP.titleFont).lineLimit(1).minimumScaleFactor(0.6)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(NP.soft).lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }
}

extension PageTitle where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A section's title, as in Droppy ("Mac controls") and the notch's pages. With an action, the
/// detail becomes a button (a chevron to go further, or a word like "Clear").
struct Header: View {
    let title: String
    var detail: String?
    var chevron = false
    var action: (() -> Void)?

    init(_ title: String, detail: String? = nil, chevron: Bool = false, action: (() -> Void)? = nil) {
        self.title = title
        self.detail = detail
        self.chevron = chevron
        self.action = action
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            if let action {
                Button {
                    Haptics.tap()
                    action()
                } label: {
                    HStack(spacing: 4) {
                        if let detail { Text(detail) }
                        if chevron { Image(systemName: "chevron.right").font(.caption.weight(.bold)) }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(NP.soft)
                    .padding(.vertical, 4).padding(.leading, 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else if let detail {
                Text(detail).font(.subheadline).foregroundStyle(NP.soft).contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 4)
    }
}

/// A header with its content under it, at the section spacing every tab uses.
struct TitledSection<Content: View>: View {
    let header: Header
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: NP.gap) {
            header
            content
        }
    }
}

// MARK: - Surfaces

/// The one card.
struct Panel<Content: View>: View {
    var padding: CGFloat = NP.padding
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(NP.panel, in: .rect(cornerRadius: NP.radius, style: .continuous))
    }
}

/// Rows in one card with hairlines between them, like a grouped list, without a List's chrome.
/// `inset` is where the hairline starts (past a row's tile).
struct RowGroup<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    var inset: CGFloat = NP.padding
    @ViewBuilder var row: (Data.Element) -> Row
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(data.enumerated()), id: \.element.id) { index, element in
                row(element)
                if index < data.count - 1 {
                    Rectangle().fill(NP.hairline).frame(height: 1 / scale).padding(.leading, inset)
                }
            }
        }
        .background(NP.panel, in: .rect(cornerRadius: NP.radius, style: .continuous))
        .clipShape(.rect(cornerRadius: NP.radius, style: .continuous))
    }
}

/// A row in a `RowGroup`: tile, title, a line under it, something on the right.
struct TileRow<Trailing: View>: View {
    let symbol: String
    let color: Color
    let title: String
    var subtitle: String?
    var dimmed = false
    /// A coding agent's tool: its brand mark instead of the symbol.
    var tool: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let tool { AgentTile(tool: tool) } else { GlyphTile(symbol: symbol, color: color) }
            }
            .opacity(dimmed ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(NP.soft).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, NP.padding)
        .padding(.vertical, 12)
        .contentShape(.rect)
    }
}

/// The icon square at a card's corner, like a Settings icon: a symbol on its colour.
struct GlyphTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.underWhite.gradient, in: .rect(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// A small coloured word in a capsule ("Waiting", "Live").
struct Pill: View {
    let text: String
    let color: Color
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color.ink)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(color.opacity(0.15), in: .capsule)
    }
}

/// A thin bar, as under the notch's music and in its stats.
struct ThinBar: View {
    let value: Double
    var color: Color = .primary

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(NP.raised)
                Capsule().fill(color).frame(width: max(4, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 4)
    }
}

/// A ring, as in the notch's stats.
struct Ring: View {
    let value: Double
    let color: Color
    var width: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: width)
            Circle().trim(from: 0, to: min(1, max(0, value)))
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// A short message floating above the bottom bar ("Deleted · Undo"), on glass.
struct Toast: View {
    let text: String
    var symbol: String?
    var action: (title: String, run: () -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            if let symbol { Image(systemName: symbol).foregroundStyle(NP.soft) }
            Text(text).lineLimit(1)
            if let action {
                Button(action.title) {
                    Haptics.tap()
                    action.run()
                }
                .fontWeight(.semibold)
                .foregroundStyle(.tint)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16).padding(.vertical, 11)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

// MARK: - Touch

/// Haptics, named by what happened rather than by generator.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notify = UINotificationFeedbackGenerator()

    /// A button: a tile, a transport control, a chip.
    static func tap() { light.impactOccurred() }
    /// Something sent off (a task added, a request to the Mac).
    static func send() { medium.impactOccurred(intensity: 0.8) }
    /// Choosing between things: a day in the week, a mode.
    static func select() { selection.selectionChanged() }
    /// A task done, a copy made, a hold completed.
    static func success() { notify.notificationOccurred(.success) }
    static func warning() { notify.notificationOccurred(.warning) }
    /// Something removed.
    static func remove() { rigid.impactOccurred(intensity: 0.9) }
    /// A tick of a ruler going by under the pointer: a picker's click, firmer on the numbered ones.
    static func detent(major: Bool) {
        if major { rigid.impactOccurred(intensity: 0.7) } else { selection.selectionChanged() }
    }
    /// Wakes the engine before a run of detents, so the first isn't late.
    static func prepare() {
        selection.prepare()
        rigid.prepare()
    }
    /// One step of a hold, getting firmer as it fills (0…1).
    static func tick(_ progress: Double) { soft.impactOccurred(intensity: 0.3 + 0.7 * progress) }
}

/// Cards and tiles sink a little under the finger, as the notch's buttons do.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
    static func pressable(_ scale: CGFloat) -> PressableStyle { PressableStyle(scale: scale) }
}

/// Press and hold to confirm something you can't take back: the card fills from the left while
/// you hold, with haptics that firm up, and fires when it's full. Let go early and it drains.
struct HoldToConfirm<Label: View>: View {
    var duration: Double = 0.9
    var tint: Color = NP.today
    let action: () -> Void
    @ViewBuilder var label: (_ progress: Double) -> Label

    @State private var progress: Double = 0
    @State private var ticking: Task<Void, Never>?

    var body: some View {
        label(progress)
            .background(alignment: .leading) {
                GeometryReader { geo in
                    tint.opacity(0.22).frame(width: geo.size.width * progress)
                }
            }
            .clipShape(.rect(cornerRadius: NP.radius, style: .continuous))
            .scaleEffect(1 - 0.03 * progress)
            .contentShape(.rect(cornerRadius: NP.radius))
            .onLongPressGesture(minimumDuration: duration, maximumDistance: 30) {
                ticking?.cancel()
                Haptics.success()
                action()
                withAnimation(.snappy.delay(0.2)) { progress = 0 }
            } onPressingChanged: { pressing in
                if pressing { start() } else { release() }
            }
            .accessibilityAction { action() }
    }

    private func start() {
        withAnimation(.linear(duration: duration)) { progress = 1 }
        ticking?.cancel()
        ticking = Task { @MainActor in
            // Haptic steps that firm up as the card fills.
            for step in 0..<6 {
                Haptics.tick(Double(step) / 6)
                try? await Task.sleep(for: .seconds(duration / 6))
                if Task.isCancelled { return }
            }
        }
    }

    private func release() {
        ticking?.cancel()
        ticking = nil
        withAnimation(.snappy) { progress = 0 }
    }
}

// MARK: - Agents

/// Each tool's colour, as in the notch.
enum AgentLook {
    static func color(_ tool: String) -> Color {
        tool == "opencode" ? Color(white: 0.45) : AgentTint.color(tool)
    }
}

/// A coding agent's tile: its brand mark on its colour, exactly as the Mac's Agents tab draws it
/// (`BrandMark`, shared through NotchDesign). A tool without a mark gets a sparkle.
struct AgentTile: View {
    let tool: String
    var size: CGFloat = 34

    var body: some View {
        Group {
            if BrandMark.has(tool) {
                // As large in its tile as on the tool's own app icon: Claude's burst nearly fills it.
                let mark = BrandMark(tool: tool)
                mark.fill(tool == "opencode" ? Color.black : .white, style: FillStyle(eoFill: mark.evenOdd))
                    .frame(width: size * markScale, height: size * markScale)
            } else {
                Image(systemName: "sparkle").font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .background(AgentLook.color(tool).underWhite.gradient, in: .rect(cornerRadius: size * 0.28, style: .continuous))
    }

    private var markScale: CGFloat {
        switch tool {
        case "claude": 0.74
        case "codex": 0.66
        case "opencode": 0.5
        default: 0.62
        }
    }
}

// MARK: - Music

extension UIImage {
    /// The image's colour, lifted so it reads on black: its average, with the brightness and
    /// saturation the notch's spectrum uses.
    var vividColor: UIColor? {
        guard let cg = cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        // A grey cover stays grey-white rather than turning a random hue.
        return s < 0.12 ? UIColor(white: 0.85, alpha: 1) : UIColor(hue: h, saturation: min(1, max(0.45, s)), brightness: max(0.85, b), alpha: 1)
    }
}

/// A track's cover, as the notch shows it: the Mac sends a small copy. Without one, the player
/// app's colour with a note.
struct Artwork: View {
    let playing: SyncMac.Playing
    var size: CGFloat = 64

    var body: some View {
        Group {
            if let data = playing.artwork, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }

    private var app: String { (playing.app ?? "").lowercased() }

    /// The player's own colour: Spotify green, Podcasts purple, everything else Music's pink.
    private var tint: Color {
        if app.contains("spotify") { return Color(red: 0.12, green: 0.73, blue: 0.33) }
        if app.contains("podcast") { return .purple }
        if app.contains("youtube") { return .red }
        return NP.music
    }

    private var symbol: String {
        if app.contains("podcast") { return "mic.fill" }
        if app.contains("youtube") || app.contains("safari") || app.contains("chrome") { return "play.rectangle.fill" }
        return "music.note"
    }
}

/// The icon's colours (widgets, the settings header and the share sheet use them sparingly).
struct IconGradient: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.42, green: 0.20, blue: 0.62), Color(red: 0.92, green: 0.32, blue: 0.47),
                                Color(red: 0.99, green: 0.60, blue: 0.35)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
