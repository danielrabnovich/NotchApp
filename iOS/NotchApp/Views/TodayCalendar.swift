import NotchDesign
import SwiftUI

// Today's calendar and weather, drawn as the notch's Home draws them on the Mac (CalendarPanel):
// an event is its calendar's colour as a bar, its title over where or when, and "Now" or "in 25 min"
// in that colour; the weather is the sky's symbol, the temperature in its colour, then the hours.

/// An event, lined up with the tasks under it: a glyph where a task has its circle, then the bar.
struct EventRow: View {
    let event: CalendarStore.Event
    /// The day it's shown under (today, or a day picked in the strip).
    let day: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: event.call != nil ? "video.fill" : "calendar")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(width: 22)
                HStack(alignment: .center, spacing: 10) {
                    Capsule().fill(event.color).frame(width: 3).padding(.vertical, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.title).font(.body.weight(.medium)).lineLimit(1)
                        if let detail { Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 8)
                    trailing(now: now)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .opacity(event.end <= now && !event.allDay ? 0.45 : 1)
        }
        .contentShape(.rect)
    }

    /// Where it is (the address's first line), else its times.
    private var detail: String? {
        if let place = event.location, !place.isEmpty { return place }
        if event.allDay { return event.calendar.isEmpty ? nil : event.calendar }
        let f = Date.FormatStyle(date: .omitted, time: .shortened)
        return "\(event.start.formatted(f)) – \(event.end.formatted(f))"
    }

    @ViewBuilder private func trailing(now: Date) -> some View {
        // A Join button from 15 minutes before until the call ends, as on the Mac.
        if let call = event.call, !event.allDay, event.end > now, event.start.timeIntervalSince(now) < 15 * 60 {
            Link(destination: call.url) {
                Text("Join").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(event.color.gradient, in: .capsule)
            }
            .simultaneousGesture(TapGesture().onEnded { Haptics.send() })
            .accessibilityLabel("Join on \(call.service)")
        } else {
            let (text, soon) = when(now: now)
            Text(text)
                .font(.subheadline.monospacedDigit().weight(soon ? .bold : .regular))
                .foregroundStyle(soon ? event.color : .secondary)
        }
    }

    /// "Now", "in 25 min" (both in its colour), "13:30", "All day".
    private func when(now: Date) -> (String, Bool) {
        if event.allDay { return ("All day", false) }
        if event.start <= now, event.end > now { return ("Now", true) }
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes > 0, minutes < 60 { return ("in \(minutes) min", true) }
        return (event.start.formatted(date: .omitted, time: .shortened), false)
    }
}

/// What holding an event offers.
struct EventMenu: View {
    let event: CalendarStore.Event

    var body: some View {
        Button("Open in Calendar", systemImage: "calendar") { CalendarStore.open(event) }
        if let call = event.call {
            Link(destination: call.url) { Label("Join on \(call.service)", systemImage: "video") }
            Button("Copy Call Link", systemImage: "link") {
                UIPasteboard.general.url = call.url
                Haptics.success()
            }
        }
        Divider()
        Button("Copy", systemImage: "doc.on.doc") {
            let time = event.allDay ? "All day" : "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
            UIPasteboard.general.string = [event.title, time, event.location].compactMap { $0 }.joined(separator: "\n")
            Haptics.success()
        }
    }
}

/// Someone's birthday, at the top of the day, as the notch's Today column starts with it.
struct BirthdayLine: View {
    let names: [String]

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "birthday.cake.fill")
                .font(.system(size: 16))
                .foregroundStyle(.pink)
                .frame(width: 22)
            Text(names.joined(separator: " · "))
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
        }
    }
}

// MARK: - Weather

/// The weather in the title row, where the notch puts it beside the calendar: the sky, the
/// temperature in its colour, today's high and low. Tap for the hours.
struct WeatherBadge: View {
    let report: WeatherStore.Report
    @Binding var open: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            Haptics.select()
            withAnimation(.snappy) { open.toggle() }
        } label: {
            HStack(spacing: 8) {
                WeatherSymbol(code: report.code, isDay: report.isDay, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int(report.temp.rounded()))°")
                        .font(.system(size: 26, weight: .semibold).monospacedDigit())
                        .foregroundStyle(readable(report.tint(report.temp)))
                        .contentTransition(.numericText())
                    HStack(spacing: 6) {
                        Text("H \(Int(report.high.rounded()))°").foregroundStyle(readable(report.tint(report.high)))
                        Text("L \(Int(report.low.rounded()))°").foregroundStyle(readable(report.tint(report.low)))
                    }
                    .font(.caption.weight(.medium).monospacedDigit())
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(0.94))
        .accessibilityLabel("\(Int(report.temp.rounded())) degrees, \(WeatherLook.describe(report.code))")
        .accessibilityHint(open ? "Hides the hours" : "Shows the next hours")
    }

    /// The notch's colours are made for black; on a light page they go deeper.
    private func readable(_ color: Color) -> Color { scheme == .dark ? color : color.mix(with: .black, by: 0.35) }
}

/// The next hours, as the notch's forecast: what to know first (rain from noon, strong sun), then
/// one column an hour with the chance of rain once any is likely.
struct ForecastPanel: View {
    let report: WeatherStore.Report
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let hours = Array(report.hours.dropFirst().prefix(6))
        let rainy = hours.contains { $0.rain >= 30 }
        let headline = report.headline
        Panel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    switch headline.kind {
                    case .rain: Image(systemName: "umbrella.fill")
                    case .sun: Image(systemName: "sun.max.fill")
                    case .wind: Image(systemName: "wind")
                    case .calm: EmptyView()
                    }
                    Text(headline.text)
                    Spacer(minLength: 8)
                    Text(WeatherLook.describe(report.code)).foregroundStyle(Color.secondary).fontWeight(.regular)
                }
                .font(.subheadline.weight(headline.kind == .calm ? .regular : .semibold))
                .foregroundStyle(color(headline.kind))
                HStack(spacing: 0) {
                    ForEach(hours) { hour in
                        VStack(spacing: 7) {
                            Text(hour.date, format: .dateTime.hour(.defaultDigits(amPM: .narrow)))
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            WeatherSymbol(code: hour.code, isDay: hour.isDay, size: 20)
                                .frame(height: 22)
                            Text("\(Int(hour.temp.rounded()))°")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(readable(report.tint(hour.temp)))
                            if rainy {
                                Text(hour.rain >= 30 ? "\(hour.rain)%" : " ")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(NP.rain)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func color(_ kind: WeatherStore.Report.Kind) -> Color {
        switch kind {
        case .rain: NP.rain
        case .sun: .orange
        case .wind, .calm: .secondary
        }
    }

    private func readable(_ color: Color) -> Color { scheme == .dark ? color : color.mix(with: .black, by: 0.35) }
}

/// The sky as a symbol: in colour on dark, as the notch draws it (white clouds, a gold sun); on a
/// light page the white clouds would vanish, so it's drawn in the sky's own colour instead.
struct WeatherSymbol: View {
    let code: Int
    let isDay: Bool
    var size: CGFloat = 20
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let image = Image(systemName: WeatherLook.symbol(code, isDay: isDay)).font(.system(size: size))
        if scheme == .dark {
            // Symbols without colours of their own (the low sun) take the sun's gold.
            image.symbolRenderingMode(.multicolor).foregroundStyle(sunny ? Color.yellow : .white)
        } else {
            image.symbolRenderingMode(.hierarchical).foregroundStyle(glow)
        }
    }

    private var sunny: Bool { isDay && code <= 1 }

    /// The colour a sky gives off (the Mac's `WeatherReport.glow`), deep enough for a light page.
    private var glow: Color {
        switch code {
        case 0, 1: isDay ? .orange : .indigo
        case 2: isDay ? .orange : .indigo
        case 51...67, 80...82: .blue
        case 71...77, 85, 86: .cyan
        case 95...99: .purple
        default: .gray
        }
    }
}

/// Asked once: the phone's calendar and the weather where you are, beside the tasks.
struct TodayInvite: View {
    let turnOn: () -> Void
    let dismiss: () -> Void

    var body: some View {
        Panel {
            HStack(alignment: .top, spacing: 12) {
                GlyphTile(symbol: "calendar", color: NP.calendar)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your day, as the notch shows it").font(.headline)
                    Text("Events from this iPhone's calendar and the weather where you are, beside your tasks. Events stay on the phone; the forecast is asked for your rough area only.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Haptics.tap()
                        turnOn()
                    } label: {
                        Text("Turn On").font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .padding(.top, 6)
                }
                Spacer(minLength: 0)
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28).background(NP.raised, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Not now")
            }
        }
    }
}
