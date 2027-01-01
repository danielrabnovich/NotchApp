import SwiftUI

// Holding Keep Awake or Timer opens this, as holding the timer in Control Center does: a ruler to
// scrub through lengths (a tick a step, a click a tick), the length large beside a Start button.

struct DurationSheet: View {
    enum Kind: String, Identifiable {
        case awake, timer
        var id: String { rawValue }
    }

    let kind: Kind
    /// What's running now, if anything, so the sheet can offer to stop it.
    let running: Bool
    let start: (Int) -> Void
    let stop: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var minutes: Int

    init(kind: Kind, minutes: Int, running: Bool, start: @escaping (Int) -> Void, stop: @escaping () -> Void) {
        self.kind = kind
        self.running = running
        self.start = start
        self.stop = stop
        _minutes = State(initialValue: Self.nearest(minutes, in: Self.stops(kind)))
    }

    /// Finer where lengths are short, coarser as they grow, so a short ruler reaches days.
    /// Timer: by the minute to 10, then 5 min to an hour, 15 to 3 h, 30 to 6 h, an hour to 12, two to 24.
    /// Keep Awake: by the quarter hour to 1 h, then 30 min to 6 h, 1 h to 12, 2 h to 24, 6 h to 2 days,
    /// a day to a week, then for good (0).
    static func stops(_ kind: Kind) -> [Int] {
        func run(_ from: Int, _ to: Int, by: Int) -> [Int] { Array(stride(from: from, through: to, by: by)) }
        switch kind {
        case .timer:
            return run(1, 10, by: 1) + run(15, 60, by: 5) + run(75, 180, by: 15) + run(210, 360, by: 30)
                + run(420, 720, by: 60) + run(840, 1440, by: 120)
        case .awake:
            return run(15, 60, by: 15) + run(90, 360, by: 30) + run(420, 720, by: 60) + run(840, 1440, by: 120)
                + run(1800, 2880, by: 360) + run(4320, 10080, by: 1440) + [0]
        }
    }

    /// The numbered ticks: two ticks apart for short labels ("5", "2h"), three once they're "12h" long.
    private static let timerLabels: Set<Int> = [5, 10, 20, 30, 40, 50, 60, 120, 180, 240, 300, 360, 540, 720, 1080, 1440]
    private static let awakeLabels: Set<Int> = [60, 120, 180, 240, 300, 360, 540, 720, 1080, 1440, 2880, 5760, 0]

    /// The stop nearest a length picked before (or on a phone with other stops).
    private static func nearest(_ minutes: Int, in stops: [Int]) -> Int {
        if minutes == 0, stops.contains(0) { return 0 }
        return stops.filter { $0 > 0 }.min { abs($0 - minutes) < abs($1 - minutes) } ?? stops[0]
    }

    private var tint: Color { kind == .timer ? NP.timer : NP.awake }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text(kind == .timer ? "Timer" : "Keep Awake").font(.headline)
                Spacer()
                if running {
                    Button(kind == .timer ? "Stop Timer" : "Let It Sleep") {
                        Haptics.tap()
                        stop()
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .tint(tint.ink)
                }
            }
            RulerPicker(stops: Self.stops(kind), selection: $minutes, tint: tint, label: label)
                .frame(height: 96)
                .accessibilityIdentifier("ruler")
            HStack(alignment: .center) {
                Button {
                    Haptics.send()
                    start(minutes)
                    dismiss()
                } label: {
                    Text(kind == .timer ? "Start Timer" : "Keep Awake")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(tint.ink)
                        .padding(.horizontal, 22).frame(height: 54)
                        .background(tint.opacity(0.18), in: .capsule)
                }
                .buttonStyle(.pressable)
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(readout)
                        .font(.system(size: 50, weight: .light).monospacedDigit())
                        .foregroundStyle(tint.ink)
                        .contentTransition(.numericText(value: Double(minutes)))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityIdentifier("readout")
                    Text(until).font(.footnote.monospacedDigit()).foregroundStyle(NP.soft)
                }
                .animation(.snappy(duration: 0.2), value: minutes)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 8)
    }

    /// Timer: as a clock counts it down ("25:00", "1:30:00"). Keep Awake: "45m", "2h 30m", "36h",
    /// "3 days", or ∞.
    private var readout: String {
        if minutes == 0 { return "∞" }
        let h = minutes / 60, m = minutes % 60
        if kind == .timer { return h > 0 ? String(format: "%d:%02d:00", h, m) : "\(m):00" }
        if minutes >= 2880, minutes % 1440 == 0 { return "\(minutes / 1440) days" }
        return h == 0 ? "\(m)m" : m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// When it ends: a time today, a weekday within the week.
    private var until: String {
        if minutes == 0 { return "Until you turn it off" }
        let date = Date.now.addingTimeInterval(Double(minutes) * 60)
        let time = date.formatted(date: .omitted, time: .shortened)
        let end = Calendar.current.isDateInToday(date) ? time
            : Calendar.current.isDateInTomorrow(date) ? "tomorrow \(time)"
            : date.formatted(.dateTime.weekday(.wide).hour().minute())
        return kind == .timer ? "Ends \(Calendar.current.isDateInToday(date) ? "at " : "")\(end)"
            : "Awake until \(end)"
    }

    /// The ruler's numbers: minutes under an hour, then hours, then days.
    private func label(_ value: Int) -> String? {
        guard (kind == .timer ? Self.timerLabels : Self.awakeLabels).contains(value) else { return nil }
        if value == 0 { return "∞" }
        if value < 60 { return "\(value)" }
        if value >= 2880, value % 1440 == 0 { return "\(value / 1440)d" }
        return "\(value / 60)h"
    }
}

/// A horizontal ruler that scrolls under a fixed pointer: a tick per stop, the ticks up to the pointer
/// lit in the tint, those past it dim, the ends fading out.
struct RulerPicker: View {
    let stops: [Int]
    @Binding var selection: Int
    let tint: Color
    let label: (Int) -> String?
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var index = 0

    private let step: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let inset = max(0, geo.size.width / 2 - step / 2)
            VStack(spacing: 6) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(stops.indices, id: \.self) { i in
                            tick(i).frame(width: step).id(i)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, inset, for: .scrollContent)
                .scrollPosition($position, anchor: .center)
                .onScrollGeometryChange(for: Int.self) { g in
                    Int(((g.contentOffset.x + g.contentInsets.leading) / step).rounded())
                } action: { _, i in
                    let i = min(max(i, 0), stops.count - 1)
                    guard i != index else { return }
                    index = i
                    selection = stops[i]
                    Haptics.detent(major: label(stops[i]) != nil)
                }
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                           .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                Image(systemName: "triangle.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
        .onAppear {
            index = stops.firstIndex(of: selection) ?? 0
            Haptics.prepare()
            position.scrollTo(id: index, anchor: .center)
        }
        .accessibilityElement()
        .accessibilityLabel("Length")
        .accessibilityValue(label(selection) ?? MacLength.spoken(selection))
        .accessibilityAdjustableAction { direction in
            let i = direction == .increment ? min(index + 1, stops.count - 1) : max(index - 1, 0)
            withAnimation(.snappy) { position.scrollTo(id: i, anchor: .center) }
        }
    }

    private func tick(_ i: Int) -> some View {
        let lit = i <= index
        let text = label(stops[i])
        return VStack(spacing: 8) {
            Text(text ?? " ")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(lit ? AnyShapeStyle(tint.ink) : AnyShapeStyle(NP.soft))
                .fixedSize()
                .frame(height: 18)
            Capsule()
                .frame(width: 3, height: text == nil ? 44 : 52)
                .frame(height: 52, alignment: .center)
        }
        // Past the pointer: dim ticks, and grey numbers, which still have to be read to pick one.
        .foregroundStyle(tint.opacity(lit ? 1 : 0.35))
    }
}

/// A length said aloud: "25 minutes", "2 hours 30 minutes", "until you turn it off".
enum MacLength {
    static func spoken(_ minutes: Int) -> String {
        if minutes == 0 { return "Until you turn it off" }
        let h = minutes / 60, m = minutes % 60
        let hours = h == 1 ? "1 hour" : "\(h) hours"
        let mins = m == 1 ? "1 minute" : "\(m) minutes"
        return h == 0 ? mins : m == 0 ? hours : "\(hours) \(mins)"
    }
}
