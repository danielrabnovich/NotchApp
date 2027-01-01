import CoreImage.CIFilterBuiltins
import NotchKit
import SwiftUI

/// A card drawn as what it's about, rather than in dots: words on the left, as every card has them,
/// and its face behind or beside them.
struct FaceCard: View {
    let card: DrawnCard
    let face: Face
    let colors: (UInt32, UInt32)
    /// "Copy ↩", when Return would.
    let hint: (Color) -> AnyView
    let width: CGFloat

    private var narrow: Bool { width < 480 }

    var body: some View {
        switch face {
        case let .colour(value, shades): ColourFace(value: value, shades: shades, width: narrow ? width * 0.4 : width * 0.47) { words(ink: value) }
        case let .contrast(ink, ground):
            beside { ContrastSample(ink: ink, ground: ground, small: narrow).frame(width: narrow ? width * 0.4 : 260) }
        case let .gradient(stops, angle):
            // The words beside it, not over it: a gradient can be white under one word and black under the next.
            beside(size: 24, mono: true) { Rectangle().fill(Self.gradient(stops, angle)).frame(width: narrow ? width * 0.4 : width * 0.47) }
        case let .schedule(days, dates, minutes, now):
            beside { ScheduleFace(days: days, dates: dates, minutes: minutes, now: now).frame(width: narrow ? width * 0.42 : 300).padding(.trailing, 16) }
        case .flaps(let clock):
            beside(size: 30) { HStack(spacing: 18) { Flaps(text: clock, small: narrow); if !narrow { ValueList(values: card.values ?? []) } }.padding(.trailing, 16) }
        case .plate(let groups): PlateFace(groups: groups, detail: card.detail, values: narrow ? [] : card.values ?? [], hint: hint(.white))
        case .barcode(let bytes): beside(size: 27, mono: true) { Barcode(bytes: bytes).frame(width: narrow ? width * 0.4 : 290).padding(.trailing, 16) }
        case let .token(parts, spent, claims):
            beside(size: 27, under: spent.map { AnyView(LifeBar(spent: $0)) }) { CodePane(lines: claims, more: 0).frame(width: narrow ? width * 0.5 : 330) }
                .overlay(alignment: .bottom) { TokenParts(parts: parts) }
        case let .code(lines, more): beside(size: 27) { CodePane(lines: lines, more: more).frame(width: narrow ? width * 0.52 : 400) }
        case .marked(let spans): beside(size: 30) { Marked(spans: spans).frame(width: narrow ? width * 0.45 : 340, alignment: .leading).padding(.trailing, 16) }
        case .status(let code): beside(size: 30) { StatusFace(code: code, small: narrow).frame(width: narrow ? width * 0.35 : 250) }
        case let .network(address, prefix):
            beside(size: 30) {
                HStack(spacing: 20) {
                    if !narrow { ValueList(values: card.values ?? []) }
                    NetworkFace(address: address, prefix: prefix, small: narrow)
                }
                .padding(.trailing, 18)
            }
        case .keys(let bits): beside(size: 34, mono: true) { PermissionKeys(bits: bits, small: narrow).padding(.trailing, 18) }
        case .turned(let pairs): beside(size: 27, mono: true) { Pairs(pairs: narrow ? Array(pairs.prefix(2)) : pairs).padding(.trailing, 16) }
        case let .frame(w, h): beside { Blueprint(w: w, h: h).frame(width: narrow ? width * 0.45 : 270) }
        case let .curve(a, b, c, d): beside(size: 30) { CurveFace(a: a, b: b, c: c, d: d, small: narrow).padding(.trailing, 22) }
        case .glyph(let s):
            beside(size: 21) {
                HStack(spacing: 22) { if !narrow { ValueList(values: card.values ?? []) }; Specimen(text: s).frame(width: narrow ? 90 : 130) }
            }
        case .qr(let s): beside(size: 27) { QRTile(text: s).padding(.trailing, 14) }
        case let .secret(s, bits): SecretFace(text: s, bits: bits, detail: card.detail, hint: hint(.white), small: narrow)
        case .page(let s): beside { Paper(text: s).frame(width: narrow ? width * 0.45 : 280).padding(.trailing, 26) }
        case .entry(let entry): beside(size: 30, serif: true) { EntryPage(entry: entry).frame(width: narrow ? width * 0.55 : 370).padding(.trailing, narrow ? 10 : 22) }
        case let .month(blanks, days, today, first): beside(size: narrow ? 24 : 34) { MonthPage(blanks: blanks, days: days, today: today, first: first).frame(width: narrow ? 168 : 232).padding(.trailing, narrow ? 10 : 24) }
        case .bars(let bars): beside(size: 34) { Bars(bars: bars, small: narrow).frame(width: narrow ? width * 0.5 : 320).padding(.trailing, 16) }
        case .list:
            beside(size: 24, mono: true) { ValueGrid(values: Array((card.values ?? []).prefix(narrow ? 3 : 6)), columns: narrow ? 1 : 2).frame(width: narrow ? width * 0.45 : 340).padding(.trailing, 12) }
        }
    }

    /// The words on the left, and the face on the right at the card's full height.
    private func beside(size: CGFloat = 38, mono: Bool = false, serif: Bool = false, under: AnyView? = nil, @ViewBuilder _ art: () -> some View) -> some View {
        HStack(spacing: 14) {
            words(size: size, mono: mono, serif: serif, under: under).frame(maxWidth: .infinity, alignment: .leading)
            art().frame(maxHeight: .infinity)
        }
        .background { Rectangle().fill(LinearGradient(colors: [Color(hex: colors.0), Color(hex: colors.1)], startPoint: .topTrailing, endPoint: .bottomLeading)) }
    }

    /// `ink`: what it's written over, when that's a colour of the person's own.
    private func words(ink ground: UInt32? = nil, size: CGFloat = 38, mono: Bool = false, serif: Bool = false, under: AnyView? = nil) -> some View {
        let ink = ground.map(Color.reading(on:)) ?? .white
        return VStack(alignment: .leading, spacing: 1) {
            hint(ink)
            Spacer(minLength: 0)
            Text(card.title)
                .font(.system(size: size, weight: .semibold, design: mono ? .monospaced : serif ? .serif : .default))
                .tracking(mono ? -0.6 : -size * 0.02)
                .contentTransition(.opacity)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(card.detail)
                .font(.system(size: 12))
                .foregroundStyle(ink.opacity(ground == nil ? 0.8 : 0.95))
                .lineLimit(card.face.map { if case .glyph = $0 { 1 } else { 2 } } ?? 1)
                .fixedSize(horizontal: false, vertical: true)
            under
        }
        .foregroundStyle(ink)
        .padding(.leading, 14)
        .padding(.top, 9)
        .padding(.bottom, 11)
    }

    /// CSS's angles: 0 is up, 90 to the right.
    private static func gradient(_ stops: [UInt32], _ angle: Int) -> LinearGradient {
        let a = Double(angle) * .pi / 180, x = sin(a) / 2, y = -cos(a) / 2
        return LinearGradient(colors: stops.map { Color(hex: $0) }, startPoint: UnitPoint(x: 0.5 - x, y: 0.5 - y), endPoint: UnitPoint(x: 0.5 + x, y: 0.5 + y))
    }
}

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
    /// White where white reads over it (4.5:1), and black everywhere else, where black always does.
    static func reading(on ground: UInt32) -> Color { Shades.contrast(ground, 0xFFFFFF) >= 4.5 ? .white : .black.opacity(0.88) }
}

/// Copies something of a card's, and says so for a moment.
private struct CopyButton<Label: View>: View {
    let text: String
    @ViewBuilder let label: (_ hovering: Bool, _ copied: Bool) -> Label
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            Haptics.tap()
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: { label(hovering, copied).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Copy \(text.prefix(80))")
            .accessibilityLabel("Copy \(text)")
    }
}

private struct ValueList: View {
    let values: [CardValue]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
            ForEach(values, id: \.name) { v in
                GridRow {
                    Text(v.name).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.75)).gridColumnAlignment(.trailing)
                    CopyButton(text: v.text) { hovering, copied in
                        Text(copied ? "Copied" : v.text)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(hovering || copied ? 1 : 0.85))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(hovering ? 0.16 : 0)))
                    }
                }
            }
        }
        .fixedSize()
    }
}

private struct ValueGrid: View {
    let values: [CardValue]
    let columns: Int

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: columns), spacing: 5) {
            ForEach(values, id: \.name) { v in
                CopyButton(text: v.text) { hovering, copied in
                    Text(copied ? "Copied" : v.text)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(hovering ? 0.18 : 0.08)))
                }
            }
        }
    }
}

// MARK: - Colours

/// A paint sample: the colour itself, and its tints and shades as strips that open under the pointer.
private struct ColourFace<Words: View>: View {
    let value: UInt32
    let shades: [UInt32]
    let width: CGFloat
    @ViewBuilder let words: Words
    @State private var over: Int?

    var body: some View {
        HStack(spacing: 0) {
            words.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                ForEach(Array(shades.enumerated()), id: \.offset) { i, shade in
                    let open = over == i, hex = String(format: "#%06X", shade), ink = Color.reading(on: shade)
                    CopyButton(text: hex) { _, copied in
                        Rectangle().fill(Color(hex: shade))
                            .overlay(alignment: .bottom) {
                                VStack(spacing: 2) {
                                    if open { Text(copied ? "Copied" : hex).font(.system(size: 10.5, weight: .semibold, design: .monospaced)) }
                                    if open || width > 240 { Text(Shades.names[i]).font(.system(size: 9, weight: .medium)) }
                                }
                                .foregroundStyle(ink).fixedSize().padding(.bottom, 9)
                            }
                            .overlay(alignment: .top) { if shade == value { Circle().fill(ink.opacity(0.8)).frame(width: 5, height: 5).padding(.top, 11) } }
                    }
                    .frame(width: open ? max(62, width / 11) : over == nil ? width / 11 : (width - max(62, width / 11)) / 10)
                    .onHover { if $0 { over = i } else if over == i { over = nil } }
                }
            }
            .frame(width: width)
            .animation(.spring(duration: 0.28, bounce: 0.1), value: over)
        }
        .background(Color(hex: value))
    }
}

private struct ContrastSample: View {
    let ink: UInt32, ground: UInt32
    let small: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text("Aa").font(.system(size: small ? 36 : 52, weight: .semibold, design: .serif))
            VStack(alignment: .leading, spacing: 3) {
                Text(small ? "Large" : "Large, 18 pt").font(.system(size: 18, weight: .medium))
                Text(small ? "And small" : "And at the size of most text.").font(.system(size: 11))
            }
            .fixedSize()
        }
        .foregroundStyle(Color(hex: ink))
        .padding(.leading, small ? 12 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(hex: ground))
        .clipped()
    }
}

// MARK: - Time

private struct ScheduleFace: View {
    let days: [Bool], dates: [Int], minutes: [Int], now: Int

    var body: some View {
        let first = Calendar.current.firstWeekday - 1, names = Calendar.current.veryShortStandaloneWeekdaySymbols
        VStack(alignment: .leading, spacing: 13) {
            if !dates.isEmpty {
                // The month, a tile a day.
                HStack(spacing: 2) {
                    ForEach(1..<32, id: \.self) { d in
                        let on = dates.contains(d)
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(on ? Color(hex: 0x6EE7A8) : .white.opacity(0.09)).frame(maxWidth: .infinity).frame(height: 22)
                    }
                }
            }
            if dates.isEmpty || days.contains(true) { HStack(spacing: 5) {
                ForEach(0..<7, id: \.self) { i in
                    let d = (i + first) % 7, on = days.indices.contains(d) && days[d]
                    Text(names[d])
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(on ? Color(hex: 0x06251A) : .white.opacity(0.65))
                        .frame(maxWidth: .infinity).frame(height: 22)
                        .background(Capsule().fill(on ? Color(hex: 0x6EE7A8) : .white.opacity(0.07)))
                }
            } }
            VStack(spacing: 4) {
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.09)).frame(height: 8)
                        // One shape: a minute-by-minute schedule has hundreds of marks.
                        Path { p in
                            let bar: CGFloat = minutes.count > 48 ? 1 : 3
                            for m in minutes { p.addRoundedRect(in: CGRect(x: CGFloat(m) / 1440 * (w - bar), y: 0, width: bar, height: 20), cornerSize: CGSize(width: bar / 2, height: bar / 2)) }
                        }
                        .fill(Color(hex: 0x6EE7A8))
                        if !minutes.isEmpty { Circle().fill(.white).frame(width: 6, height: 6).offset(x: CGFloat(now) / 1440 * w - 3).help("Now") }
                    }
                }
                .frame(height: 20)
                HStack {
                    ForEach(["0", "6", "12", "18", "24"], id: \.self) { h in
                        Text(h).font(.system(size: 9).monospacedDigit()).foregroundStyle(.white.opacity(0.65))
                        if h != "24" { Spacer(minLength: 0) }
                    }
                }
            }
        }
    }
}

/// A departure board's digits.
private struct Flaps: View {
    let text: String
    let small: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, c in
                if c == ":" { Text(":").font(.system(size: small ? 16 : 24, weight: .medium)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 1) } else {
                    Text(String(c))
                        .font(.system(size: small ? 20 : 32, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color(hex: 0xFFE9C7))
                        .frame(width: small ? 17 : 27, height: small ? 28 : 44)
                        .background {
                            VStack(spacing: 0) { Color(hex: 0x2B2420); Color(hex: 0x1D1815) }
                                .clipShape(RoundedRectangle(cornerRadius: small ? 4 : 6, style: .continuous))
                        }
                        // The seam goes over the digit: it's printed on both halves.
                        .overlay { Rectangle().fill(.black.opacity(0.55)).frame(height: 1.5) }
                }
            }
        }
        .fixedSize()
    }
}

// MARK: - Identifiers

/// An identifier stamped on a plate, its version picked out.
private struct PlateFace: View {
    let groups: [String], detail: String, values: [CardValue]
    let hint: AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hint
            Spacer(minLength: 0)
            id.lineLimit(1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                Spacer(minLength: 8)
                ForEach(values, id: \.name) { v in
                    CopyButton(text: v.text) { hovering, copied in
                        Text(copied ? "Copied" : v.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 8).frame(height: 19)
                            .background(Capsule().fill(.white.opacity(hovering ? 0.2 : 0.1)))
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 9)
        .background { Rectangle().fill(LinearGradient(colors: [Color(hex: 0x3A4152), Color(hex: 0x232836), Color(hex: 0x2E3444)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
    }

    private var id: Text {
        let tints: [UInt32] = [0xFFFFFF, 0x9CC8FF, 0xFFFFFF, 0x9CC8FF, 0xFFFFFF]
        let font = Font.system(size: 27, weight: .medium, design: .monospaced)
        return groups.enumerated().reduce(Text(verbatim: "")) { all, g in
            let (i, s) = g, tint = Color(hex: tints[i % tints.count])
            let dash = i == 0 ? Text(verbatim: "") : Text(verbatim: "-").font(font).foregroundColor(.white.opacity(0.3))
            guard i == 2, let version = s.first else { return all + dash + Text(verbatim: s).font(font).foregroundColor(tint) }
            return all + dash + Text(verbatim: String(version)).font(font).foregroundColor(Color(hex: 0xFFC46B)) + Text(verbatim: String(s.dropFirst())).font(font).foregroundColor(tint)
        }
    }
}

/// A hash by eye: two that differ anywhere look nothing alike.
private struct Barcode: View {
    let bytes: [UInt8]

    var body: some View {
        GeometryReader { g in
            let n = max(bytes.count, 1), step = g.size.width / CGFloat(n), bar = step * 0.62
            HStack(spacing: step - bar) {
                ForEach(Array(bytes.enumerated()), id: \.offset) { _, b in
                    Capsule().fill(Color(hue: Double(b >> 4) / 16, saturation: 0.5, brightness: 0.97))
                        .frame(width: bar, height: 14 + CGFloat(b & 15) / 15 * (g.size.height - 44))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

private enum TokenColors { static let all: [UInt32] = [0xFF7A93, 0xB79BFF, 0x5CD6F0] }

/// Along the foot of the card: header, what it says, signature, each as long as it is.
private struct TokenParts: View {
    let parts: [Int]

    var body: some View {
        GeometryReader { g in
            let whole = CGFloat(max(1, parts.reduce(0, +)))
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { i, n in
                    Rectangle().fill(Color(hex: TokenColors.all[i % 3])).frame(width: max(0, CGFloat(n) / whole * (g.size.width - 4)))
                }
            }
        }
        .frame(height: 4)
    }
}

/// How much of a token's life has gone.
private struct LifeBar: View {
    let spent: Double

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                Capsule().fill(spent >= 1 ? Color(hex: 0xFF8A80) : Color(hex: 0xB79BFF)).frame(width: max(5, g.size.width * spent))
            }
        }
        .frame(maxWidth: 150).frame(height: 5)
        .padding(.top, 7).padding(.bottom, 3)
    }
}

// MARK: - Code

/// An editor's pane, at the card's right edge.
struct CodePane: View {
    let lines: [CodeLine]
    let more: Int

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(line.number.map(String.init) ?? "").foregroundStyle(.white.opacity(line.change == nil ? 0.5 : 0.65)).frame(width: 20, alignment: .trailing)
                        if lines.contains(where: { $0.change != nil }) {
                            Text(line.change == .added ? "+" : line.change == .removed ? "−" : " ").foregroundStyle(.white.opacity(0.8))
                        }
                        text(line).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 15.5)
                    .background(line.change == .added ? Color(hex: 0x2FBF71).opacity(0.22) : line.change == .removed ? Color(hex: 0xFF5D5D).opacity(0.24) : .clear)
                }
                if more > 0 { Text("\(more) more lines, all of them copied").foregroundStyle(.white.opacity(0.65)).padding(.leading, 29).frame(height: 18) }
            }
            .font(.system(size: 11, design: .monospaced))
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black.opacity(0.38))
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.07)).frame(width: 1) }
    }

    private func text(_ line: CodeLine) -> Text {
        line.pieces.reduce(Text(verbatim: "")) { $0 + Text(verbatim: $1.text).foregroundColor(Self.color($1.kind)) }
    }

    private static func color(_ kind: CodeLine.Kind) -> Color {
        switch kind {
        case .plain: .white.opacity(0.88)
        case .key: Color(hex: 0x8FC7FF)
        case .text: Color(hex: 0xA8E6A1)
        case .number: Color(hex: 0xFFC27A)
        case .word: Color(hex: 0xF29BD4)
        case .mark: .white.opacity(0.45)
        }
    }
}

/// Text with what was found in it marked, as by a highlighter.
private struct Marked: View {
    let spans: [Face.Span]
    private static let inks: [UInt32] = [0xFFD84D, 0x7FE3D4]

    var body: some View {
        Text(spans.reduce(into: AttributedString()) { all, span in
            var s = AttributedString(span.text)
            if let hit = span.hit {
                s.backgroundColor = Color(hex: Self.inks[hit % 2])
                s.foregroundColor = Color(hex: 0x1B1020)
                s.font = .system(size: 13.5, weight: .semibold, design: .monospaced)
            }
            all += s
        })
        .font(.system(size: 13.5, design: .monospaced))
        .foregroundStyle(.white.opacity(0.75))
        .lineSpacing(4)
        .lineLimit(4)
    }
}

// MARK: - The web

/// The number as a poster would have it.
private struct StatusFace: View {
    let code: Int
    let small: Bool

    var body: some View {
        let digits = String(code)
        // Tightened between the digits only: after the last one, it trims that digit's edge off.
        (Text(digits.dropLast()).tracking(small ? -3 : -6) + Text(digits.suffix(1)))
            .font(.system(size: small ? 58 : 106, weight: .heavy, design: .rounded))
            .foregroundStyle(.white.opacity(0.6))
            .fixedSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .padding(.trailing, small ? 10 : 16)
    }
}

/// An address's 32 bits as a skyline, the network's lit and the hosts' not.
private struct NetworkFace: View {
    let address: UInt32, prefix: Int
    let small: Bool

    var body: some View {
        let lit = Color(hex: 0x6FE3D0), cell: CGFloat = small ? 2.5 : 5
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: small ? 5 : 11) {
                ForEach(0..<4, id: \.self) { o in
                    VStack(spacing: 6) {
                        HStack(alignment: .bottom, spacing: small ? 1 : 2) {
                            ForEach(0..<8, id: \.self) { b in
                                let i = o * 8 + b, on = address >> UInt32(31 - i) & 1 == 1
                                RoundedRectangle(cornerRadius: 1.5).fill(i < prefix ? lit : .white.opacity(0.25)).frame(width: cell, height: on ? 30 : 12)
                            }
                        }
                        .frame(height: 30, alignment: .bottom)
                        Text(String(address >> UInt32(24 - o * 8) & 0xFF)).font(.system(size: small ? 10 : 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
            if !small {
                HStack(spacing: 5) {
                    Circle().fill(lit).frame(width: 6, height: 6)
                    Text("\(prefix) network")
                    Circle().fill(.white.opacity(0.3)).frame(width: 6, height: 6).padding(.leading, 6)
                    Text("\(32 - prefix) host")
                }
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .fixedSize()
    }
}

/// Read, write and run as keys, pressed in for what's allowed.
private struct PermissionKeys: View {
    let bits: Int
    let small: Bool

    var body: some View {
        let size: CGFloat = small ? 15 : 30
        HStack(spacing: small ? 7 : 16) {
            ForEach(0..<3, id: \.self) { who in
                VStack(spacing: 8) {
                    HStack(spacing: small ? 2 : 4) {
                        ForEach(0..<3, id: \.self) { what in
                            let on = bits >> (8 - who * 3 - what) & 1 == 1
                            Text(["R", "W", "X"][what])
                                .font(.system(size: size * 0.43, weight: .bold, design: .rounded))
                                .foregroundStyle(on ? Color(hex: 0x1A2236) : .white.opacity(0.6))
                                .frame(width: size, height: size)
                                .background {
                                    let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                                    if on { shape.fill(Color(hex: 0x8D9AB8)).offset(y: small ? 1 : 2.5); shape.fill(Color(hex: 0xF2F5FF)) }
                                    else { shape.fill(.white.opacity(0.05)); shape.strokeBorder(.white.opacity(0.12), lineWidth: 1) }
                                }
                        }
                    }
                    Text(["Owner", "Group", "Everyone"][who]).font(.system(size: small ? 8.5 : 10.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
            }
        }
        .fixedSize()
    }
}

/// What went in, over what it came out as.
private struct Pairs: View {
    let pairs: [Face.Pair]
    private static let tints: [UInt32] = [0x8FD0FF, 0xFFC27A, 0xA8E6A1, 0xF29BD4, 0xB79BFF]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { i, p in
                let tint = Color(hex: Self.tints[i % 5])
                VStack(spacing: 5) {
                    Text(p.from).foregroundStyle(.white.opacity(0.8))
                    Image(systemName: "arrow.down").font(.system(size: 8, weight: .bold)).foregroundStyle(tint.opacity(0.7))
                    Text(p.to).foregroundStyle(tint)
                }
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(minWidth: 40).frame(height: 66)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
            }
        }
        .fixedSize()
    }
}

// MARK: - Sizes and curves

private struct Blueprint: View {
    let w: Int, h: Int

    var body: some View {
        GeometryReader { g in
            let room = CGSize(width: g.size.width - 76, height: g.size.height - 40)
            let scale = min(room.width / CGFloat(w), room.height / CGFloat(h))
            let size = CGSize(width: max(3, CGFloat(w) * scale), height: max(3, CGFloat(h) * scale))
            ZStack {
                Path { p in
                    for x in stride(from: 0, through: g.size.width, by: 13) { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height)) }
                    for y in stride(from: 0, through: g.size.height, by: 13) { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y)) }
                }
                .stroke(.white.opacity(0.06), lineWidth: 1)
                Rectangle().fill(.white.opacity(0.08)).overlay(Rectangle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5)).frame(width: size.width, height: size.height)
                    .overlay(alignment: .top) { label(w).fixedSize().offset(y: -17) }
                    .overlay(alignment: .trailing) { label(h).fixedSize().alignmentGuide(.trailing) { $0[.leading] - 6 } }
            }
            .frame(width: g.size.width, height: g.size.height)
            .offset(y: 5)
        }
        .clipped()
    }

    private func label(_ n: Int) -> some View { Text(String(n)).font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundStyle(Color(hex: 0xA9CCFF)) }
}

/// The curve with its two handles, and something moving by it.
private struct CurveFace: View {
    let a: Double, b: Double, c: Double, d: Double
    let small: Bool
    @State private var there = false

    var body: some View {
        let side: CGFloat = 58
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * side, y: (1 - min(1.3, max(-0.3, y))) * side) }
        return HStack(spacing: 24) {
            if !small {
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1)).frame(width: 130, height: 4)
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0xC9B6FF)).frame(width: 24, height: 24)
                        .offset(x: there ? 106 : 0)
                }
                .frame(width: 130)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.06))
                RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.12), lineWidth: 1)
                Path { p in p.move(to: at(0, 0)); p.addLine(to: at(a, b)); p.move(to: at(1, 1)); p.addLine(to: at(c, d)) }.stroke(Color(hex: 0xFF8FB8).opacity(0.8), lineWidth: 1.2)
                Path { p in p.move(to: at(0, 0)); p.addCurve(to: at(1, 1), control1: at(a, b), control2: at(c, d)) }
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                ForEach(0..<2, id: \.self) { i in
                    Circle().fill(Color(hex: 0xFF8FB8)).frame(width: 7, height: 7).position(i == 0 ? at(a, b) : at(c, d))
                }
            }
            .frame(width: side, height: side)
        }
        .onAppear(perform: run)
        .onChange(of: [a, b, c, d]) { run() }
        .onHover { if $0 { run() } }
    }

    /// Once across, and again when the curve changes or it's pointed at.
    private func run() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { there = true; return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { there = false }
        withAnimation(.timingCurve(a, b, c, d, duration: 0.9).delay(0.12)) { there = true }
    }
}

// MARK: - Letters and pages

/// A letter between its guide lines, as a type foundry shows one.
private struct Specimen: View {
    let text: String

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Rectangle().fill(Color(hex: 0x6BB8FF).opacity(0.5)).frame(height: 1)
                Spacer()
                Rectangle().fill(Color(hex: 0xFF7A93).opacity(0.6)).frame(height: 1)
            }
            .frame(height: 50)
            Text(text).font(.system(size: 70, weight: .regular, design: .serif)).lineLimit(1).minimumScaleFactor(0.3).offset(y: -2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.25))
    }
}

private struct QRTile: View {
    let text: String

    var body: some View {
        Group {
            if let image = QRPicture.image(text, side: 220) { Image(nsImage: image).resizable().interpolation(.none).aspectRatio(1, contentMode: .fit) } else { Color.white }
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white))
        .aspectRatio(1, contentMode: .fit)
        .padding(.vertical, 11)
    }
}

enum QRPicture {
    /// Black on white, each module a whole number of pixels so it stays sharp.
    static func image(_ text: String, side: CGFloat) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let scale = max(1, (side / code.extent.width).rounded(.up))
        let big = code.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(big, from: big.extent) else { return nil }
        return NSImage(cgImage: cg, size: big.extent.size)
    }
}

/// A password large enough to read out, its figures and symbols told apart, and how hard it'd be to guess.
private struct SecretFace: View {
    let text: String, bits: Int, detail: String
    let hint: AnyView
    let small: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hint
            Spacer(minLength: 0)
            text.reduce(Text(verbatim: "")) { all, c in
                all + Text(verbatim: String(c)).foregroundColor(c.isNumber ? Color(hex: 0x7FD6FF) : c.isLetter ? .white : Color(hex: 0xFFB36B))
            }
            .font(.system(size: 31, weight: .medium, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.35)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { i in Capsule().fill(bits >= [1, 50, 70, 90, 110][i] ? Color(hex: 0x6EE7A8) : .white.opacity(0.15)).frame(width: small ? 12 : 26, height: 5) }
                }
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
        }
        .padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { Rectangle().fill(LinearGradient(colors: [Color(hex: 0x123A31), Color(hex: 0x081A17)], startPoint: .topTrailing, endPoint: .bottomLeading)) }
    }
}

/// A sheet of paper coming up from the card's foot.
private struct Paper: View {
    let text: String

    var body: some View {
        Text(text.isEmpty ? " " : text)
            .font(.system(size: 9.5, design: .serif))
            .lineSpacing(2.5)
            .foregroundStyle(Color(hex: 0x3A332A))
            .padding(.horizontal, 20).padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: 0xF6F0E3))
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
            .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
            .padding(.top, 14)
            .clipped()
    }
}

/// A word's entry, as it's printed.
private struct EntryPage: View {
    let entry: Entry?
    private let ink = Color(hex: 0x2E2822)

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array((entry?.parts ?? []).prefix(2).enumerated()), id: \.offset) { _, part in
                Text(part.kind).font(.system(size: 11.5, design: .serif).italic()).foregroundStyle(Color(hex: 0x9C2F3B))
                ForEach(Array(part.senses.enumerated()), id: \.offset) { i, sense in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if part.senses.count > 1 { Text("\(i + 1)").font(.system(size: 10.5, weight: .bold, design: .serif)).foregroundStyle(ink.opacity(0.6)) }
                        Text(sense).font(.system(size: 12, design: .serif)).foregroundStyle(ink).lineLimit(part.senses.count > 1 ? 2 : 5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The rest of a long entry runs off the page.
        .frame(height: LiveCardView.tallHeight - 12, alignment: .top)
        .background(Color(hex: 0xF6F0E3))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
        .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
        .padding(.top, 12)
    }
}

/// A page off a wall calendar.
private struct MonthPage: View {
    let blanks: Int, days: Int, today: Int?, first: Int

    var body: some View {
        let names = Calendar.current.veryShortStandaloneWeekdaySymbols, rows = (blanks + days + 6) / 7, red = Color(hex: 0xD13438)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in Text(names[(i + first) % 7]).font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white).frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, 8).frame(height: 19).background(red)
            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            let day = row * 7 + column - blanks + 1, weekend = [0, 6].contains((column + first) % 7)
                            Text((1...days).contains(day) ? String(day) : " ")
                                .font(.system(size: 11, weight: day == today ? .bold : .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(day == today ? .white : Color(hex: 0x26262B).opacity(weekend ? 0.68 : 0.9))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background { if day == today { Circle().fill(red).frame(width: 17, height: 17) } }
                        }
                    }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .background(Color(hex: 0xFBFBFA))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
        .padding(.vertical, 9)
    }
}

private struct Bars: View {
    let bars: [Face.Bar]
    let small: Bool

    var body: some View {
        VStack(spacing: 6) {
            ForEach(bars, id: \.name) { b in
                HStack(spacing: 8) {
                    if !small { Text(b.name).font(.system(size: 10.5, weight: b.asked ? .semibold : .regular)).foregroundStyle(.white.opacity(b.asked ? 1 : 0.6)).frame(width: 64, alignment: .trailing) }
                    GeometryReader { g in
                        Capsule().fill(b.asked ? Color(hex: 0x7DB4FF) : .white.opacity(0.18)).frame(width: max(8, g.size.width * b.share), height: 8).frame(maxHeight: .infinity)
                    }
                    Text(b.value).font(.system(size: 10.5, weight: b.asked ? .semibold : .regular).monospacedDigit()).foregroundStyle(.white.opacity(b.asked ? 1 : 0.6)).frame(width: 74, alignment: .leading).lineLimit(1)
                }
                .frame(height: 14)
            }
        }
    }
}
