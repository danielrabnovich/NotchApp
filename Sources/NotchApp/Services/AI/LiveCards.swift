import AppKit
import EventKit
import Foundation
import IOKit.ps
import NotchDesign
import NotchKit

/// Reads what's being typed as a live card (`LiveCard`), with what the app knows that one may need:
/// cities, the day's events, the battery. All of it is on this Mac but the weather, which is asked
/// for once a whole city has been typed and the typing has paused.
@MainActor
final class LiveCards {
    static let shared = LiveCards()

    private var places: Places?
    private var loading = false
    private var luck = UInt64.random(in: 1...UInt64.max)
    private var random = LiveCards.freshBytes()
    private static func freshBytes() -> [UInt8] { (0..<96).map { _ in UInt8.random(in: 0...255) } }
    /// A UUID or a password is up: it stays the same one until it's gone.
    private var made = false
    /// A coin or a die is up: the same throw stays while its question is typed out.
    private var thrown = false

    /// The cities, read once in the background: ready by the time a question is a few letters long.
    func load(from url: URL? = Bundle.main.url(forResource: "Places", withExtension: "tsv")) {
        guard places == nil, !loading, let url else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let places = Places(contentsOf: url)
            await MainActor.run {
                LiveCards.shared.places = places
                LiveCards.shared.loading = false
                SearchSuggestions.refreshAll()
            }
        }
    }

    /// The same, at once (tests).
    func loadNow(from url: URL) { if places == nil { places = Places(contentsOf: url) } }

    /// The app itself, rather than a test: only it reads the calendar and asks for the weather.
    private let isApp = Bundle.main.bundleIdentifier?.hasPrefix("com.notchapp.") == true

    /// Stands in for what the Mac knows (tests and drawings).
    var pretend: ((inout LiveFacts) -> Void)?

    func read(_ text: String) -> LiveCard? {
        load()
        let facts = facts()
        var card = LiveCard.read(text, facts)
        if case .drawn(let drawn)? = card, drawn.again {
            if !thrown {
                thrown = true
                throwAgain()
                card = LiveCard.read(text, self.facts())
            }
        } else {
            thrown = false
        }
        if case .drawn(let drawn)? = card, drawn.made == true { made = true } else if made { made = false; random = Self.freshBytes() }
        return card ?? measured(text) ?? countdown(text, facts) ?? dates(text)
    }

    func throwAgain() { luck = UInt64.random(in: 1...UInt64.max) }

    private func facts() -> LiveFacts {
        var f = LiveFacts()
        f.places = places
        f.here = here
        f.near = here ?? zoneCity
        f.luck = luck
        f.random = random
        f.clipboard = { [isApp] in
            let pb = NSPasteboard.general
            guard isApp, !ClipboardHistory.isPrivate(types: Set((pb.types ?? []).map(\.rawValue))) else { return nil }
            return pb.string(forType: .string)
        }
        f.define = { PaletteCommands.dictionary($0) }
        f.copies = { [isApp] in
            guard isApp else { return nil }
            let texts = ClipboardHistory.shared.clips.sorted { $0.date > $1.date }.compactMap(\.text).prefix(2)
            return texts.count == 2 ? (texts[1], texts[0]) : nil
        }
        f.zoneNamed = { QuickAnswers.timeZone(for: $0) }
        f.battery = {
            let b = BatteryMonitor.shared
            guard b.hasBattery else { return nil }
            return .init(level: b.level, charging: b.isCharging, minutes: Self.batteryMinutes(charging: b.isCharging))
        }
        f.storage = {
            let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
            guard let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
                  let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity else { return nil }
            return (free, Int64(total))
        }
        f.memory = {
            let m = MemoryReader.sample()
            return m.total == 0 ? nil : (Int64(m.total) - Int64(min(m.used, m.total)), Int64(m.total))
        }
        f.busy = { self.busy(on: $0) }
        f.weather = { self.weather(at: $0, in: $1) }
        pretend?(&f)
        return f
    }

    // MARK: - Here

    /// The city set in Settings. The time zone's isn't a stand-in for a distance: it can be hundreds of miles off.
    private var here: Place? {
        let home = AppSettings.shared.homeCity.trimmingCharacters(in: .whitespaces)
        guard !home.isEmpty, let places else { return nil }
        return places.named(home) ?? home.split(separator: ",").first.flatMap { places.named(String($0)) }
    }

    private var zoneCity: Place? {
        TimeZone.current.identifier.split(separator: "/").last.flatMap { places?.named($0.replacingOccurrences(of: "_", with: " ")) }
    }

    /// Minutes to full or to empty, once macOS has worked it out.
    private static func batteryMinutes(charging: Bool) -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let minutes = about[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            return minutes > 0 && minutes < 48 * 60 ? minutes : nil
        }
        return nil
    }

    // MARK: - The day

    private var days: [Date: (at: Date, busy: [DateInterval])] = [:]

    /// The timed events of a day. Kept for a few seconds, so each letter doesn't read the calendar again.
    private func busy(on day: Date) -> [DateInterval]? {
        guard isApp, AppSettings.shared.calendarEnabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        if let known = days[day], Date().timeIntervalSince(known.at) < 15 { return known.busy }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        let found = CalendarManager.shared.summaries(from: day, to: end).filter { !$0.allDay && $0.end > $0.start }
            .map { DateInterval(start: max($0.start, day), end: min($0.end, end)) }
        days[day] = (Date(), found)
        return found
    }

    // MARK: - Weather

    /// What came back for each place (nil: nothing did), and how long it holds.
    private var forecasts: [String: (until: Date, report: WeatherReport?)] = [:]
    private var asking: (key: String, task: Task<Void, Never>)?

    private func weather(at place: Place?, in days: Int) -> LiveFacts.Weather? {
        let key = place.map { "\($0.name)|\($0.latitude)|\($0.longitude)" } ?? "here"
        if let known = forecasts[key], known.until > Date() {
            guard let report = known.report else {
                return .init(place: place?.name ?? "Here", temperature: "No forecast", detail: "the weather service didn’t answer", kind: .fog, night: false)
            }
            return Self.look(report, name: place?.name, days: days)
        }
        // Home's own report does for here.
        if place == nil, let report = TodayWeather.shared.report { return Self.look(report, name: nil, days: days) }
        guard isApp, asking?.key != key else { return nil }
        asking?.task.cancel()
        asking = (key, Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            let report = try? await WeatherService.report(at: place)
            guard !Task.isCancelled, let self else { return }
            self.forecasts[key] = (Date().addingTimeInterval(report == nil ? 30 : 1200), report)
            self.asking = nil
            SearchSuggestions.refreshAll()
        })
        return nil
    }

    /// The typing moved on: a question that's gone isn't asked.
    func forgetWeather() {
        asking?.task.cancel()
        asking = nil
    }

    private static func look(_ r: WeatherReport, name: String?, days: Int) -> LiveFacts.Weather? {
        func degrees(_ v: Double) -> String { "\(Int(v.rounded()))°" }
        let place = name ?? r.place.split(separator: ",").first.map(String.init) ?? r.place
        func kind(_ code: Int) -> LiveFacts.Weather.Kind {
            switch code {
            case 0, 1: .clear
            case 2: .partly
            case 3: .cloud
            case 45, 48: .fog
            case 71...77, 85, 86: .snow
            case 95...: .storm
            case 51...67, 80...82: .rain
            default: .cloud
            }
        }
        guard days > 0 else {
            let today = r.days.first.map { " · \(degrees($0.low)) to \(degrees($0.high))" } ?? ""
            return .init(place: place, temperature: degrees(r.currentTemp), detail: "\(WeatherLook.describe(r.currentCode).lowercased()), feels \(degrees(r.feelsLike))\(today)",
                         kind: kind(r.currentCode), night: !r.isDay)
        }
        guard r.days.indices.contains(days) else { return nil }
        let d = r.days[days], when = days == 1 ? "tomorrow" : d.date.formatted(.dateTime.weekday(.wide))
        return .init(place: "\(place), \(when)", temperature: degrees(d.high),
                     detail: "\(WeatherLook.describe(d.code).lowercased()), low \(degrees(d.low))\(d.rainChance >= 10 ? " · \(d.rainChance)% rain" : "")", kind: kind(d.code), night: false)
    }

    // MARK: - What QuickAnswers works out

    private func measured(_ text: String) -> LiveCard? {
        guard let m = QuickAnswers.measured(text) else { return nil }
        let asked = m.asked ?? "\(QuickAnswers.format(m.amount)) \(m.from)"
        if let celsius = m.celsius {
            return .drawn(DrawnCard(m.answer.title, asked, .thermometer((celsius + 20) / 65), .teal, copy: m.answer.copyValue))
        }
        guard m.amount > 0, m.value > 0 else { return nil }
        // The rate, whichever way round reads better: "1 ft is 30.48 cm", not "1 cm is 0.0328 ft".
        let rate = m.value / m.amount
        let one = m.also.map { " · " + $0 } ?? (m.amount == 1 || m.asked != nil ? "" : rate < 0.1 ? " · 1 \(m.to) is \(QuickAnswers.format(1 / rate, maxDecimals: 2)) \(m.from)"
            : " · 1 \(m.from) is \(QuickAnswers.format(rate, maxDecimals: 2)) \(m.to)")
        return .drawn(DrawnCard(m.answer.title, asked + one, .rulers(m.amount, m.value), .teal, copy: m.answer.copyValue))
    }

    private func countdown(_ text: String, _ facts: LiveFacts) -> LiveCard? {
        switch QuickAnswers.countdown(text) {
        case nil: nil
        case .waiting?: .drawn(DrawnCard("Until when?", "A date, or a day like Christmas", .days(365, done: 0), .plum))
        case let .days(n, date)?: .drawn(DrawnCards.countdown(days: n, to: date, facts))
        }
    }

    private func dates(_ text: String) -> LiveCard? {
        guard let d = QuickAnswers.dates(text) else { return nil }
        return .drawn(DrawnCard(d.title, d.detail, .days(max(1, min(1500, abs(d.days))), done: 0), .plum, copy: d.copy))
    }

    // MARK: - Timers

    static func timer(seconds: Int) -> LiveCard { .timer(total: Double(seconds), ends: nil, left: Double(seconds), started: false) }

    /// The countdown that's going, if one is.
    static var running: LiveCard? {
        let t = TimerStore.shared
        guard t.isActive, t.runningMode != .stopwatch, t.duration > 0 else { return nil }
        let left = t.displaySeconds
        return .timer(total: t.duration, ends: t.state == .running ? Date().addingTimeInterval(left) : nil, left: left, started: true)
    }
}

extension QuickAnswers.Answer {
    init(_ card: LiveCard) {
        let icon = switch card {
        case .globe: "globe"
        case .clock: "clock.fill"
        case .bill: "person.2.fill"
        case .timer: "timer"
        case .drawn: "sparkles"
        }
        self.init(title: card.title(), subtitle: card.detail(), copyValue: card.copy ?? card.title(), icon: icon)
    }
}
