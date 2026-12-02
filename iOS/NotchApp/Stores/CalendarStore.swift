import EventKit
import SwiftUI
import UIKit

/// The iPhone's own calendar, for Today: the notch's calendar on the Mac, from this phone's events.
/// Read on the phone only; nothing about them syncs or leaves it.
@MainActor
@Observable
final class CalendarStore {
    struct Event: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let color: Color
        let calendar: String
        let location: String?
        let birthday: Bool
        /// The video call in it (Zoom, Meet, Teams…), wherever the organiser put the link.
        let call: MeetingLink?
    }

    enum Access { case unknown, granted, denied }

    private(set) var access: Access = CalendarStore.status
    /// Yesterday through the next nine days: the week strip's span and then some.
    private(set) var events: [Event] = []
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var watching: NSObjectProtocol?
    @ObservationIgnored private var demo = false

    init() {
        watching = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    private static var status: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .unknown
        default: .denied
        }
    }

    func request() async {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        access = granted ? .granted : Self.status
        reload()
    }

    /// Reads them again (the scene becoming active, the store changing, access granted).
    func reload() {
        guard !demo else { return }
        access = Self.status
        guard access == .granted else { events = []; return }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let from = calendar.date(byAdding: .day, value: -1, to: today)!
        let to = calendar.date(byAdding: .day, value: 9, to: today)!
        let found = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
        events = found.map { event in
            Event(id: (event.eventIdentifier ?? UUID().uuidString) + "\(event.startDate.timeIntervalSince1970)",
                  title: event.title?.isEmpty == false ? event.title! : "Untitled",
                  start: event.startDate, end: event.endDate, allDay: event.isAllDay,
                  color: Color(cgColor: event.calendar?.cgColor ?? UIColor.systemBlue.cgColor),
                  calendar: event.calendar?.title ?? "",
                  location: event.location?.split(whereSeparator: \.isNewline).first.map(String.init),
                  birthday: event.calendar?.type == .birthday,
                  call: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
        }
        .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    /// A day's events: birthdays and all-day first, then by time.
    func events(on day: Date) -> [Event] {
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        return events.filter { $0.start < end && $0.end > start }
    }

    /// The colours of a day's calendars, once each, for the week strip's dots.
    func colors(on day: Date) -> [Color] {
        var seen = Set<String>()
        return events(on: day).filter { seen.insert($0.calendar).inserted }.map(\.color)
    }

    /// Opens the event's day in Calendar.
    static func open(_ event: Event) {
        if let url = URL(string: "calshow:\(event.start.timeIntervalSinceReferenceDate)") { UIApplication.shared.open(url) }
    }

    #if DEBUG
    func showDemo(_ events: [Event]) {
        demo = true
        access = .granted
        self.events = events
    }
    #endif
}

/// The video-call link in an event, as the Mac finds it (its MeetingLinks).
struct MeetingLink: Equatable {
    let url: URL
    /// "Zoom", "Meet", "Teams"…
    let service: String

    private static let services: [(pattern: String, name: String)] = [
        (#"https://[\w.-]*zoom\.us/(j|my|w)/[^\s<>"']+"#, "Zoom"),
        (#"https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}[^\s<>"']*"#, "Meet"),
        (#"https://teams\.microsoft\.com/l/meetup-join/[^\s<>"']+"#, "Teams"),
        (#"https://teams\.live\.com/meet/[^\s<>"']+"#, "Teams"),
        (#"https://[\w.-]*webex\.com/[^\s<>"']+"#, "Webex"),
        (#"https://facetime\.apple\.com/join[^\s<>"']+"#, "FaceTime"),
        (#"https://whereby\.com/[^\s<>"']+"#, "Whereby"),
        (#"https://[\w.-]*slack\.com/huddle/[^\s<>"']+"#, "Slack"),
        (#"https://discord\.(gg|com)/[^\s<>"']+"#, "Discord"),
    ]

    static func find(in texts: [String?]) -> MeetingLink? {
        let texts = texts.compactMap { $0 }
        for (pattern, name) in services {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for text in texts {
                if let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range, in: text) {
                    // Notes often wrap links in angle brackets or end them with punctuation.
                    let raw = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)>]"))
                    if let url = URL(string: raw) { return MeetingLink(url: url, service: name) }
                }
            }
        }
        return nil
    }
}
