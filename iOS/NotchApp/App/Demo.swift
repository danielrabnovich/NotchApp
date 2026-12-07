#if DEBUG
import NotchSync
import SwiftUI
import UIKit

/// Made-up data for screenshots: `-NPDemo YES` (debug builds only). Shown in memory, never written
/// to the shared files and never synced. Touching a task reloads the real list.
@MainActor
enum Demo {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "NPDemo") }
    /// A screen to open on (`-NPOpen clipboard|settings|thread|bottom`), for screenshots.
    static var open: String? { UserDefaults.standard.string(forKey: "NPOpen") }

    static func load(into sync: SyncCenter) {
        guard isOn else { return }
        let now = Date()
        let mac = "demo-mac"
        let calendar = Calendar.current
        func today(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
        }

        sync.macs.showDemo(MacSnapshot(
            macs: [SyncMac(id: mac, name: "Studio MacBook", battery: 78, charging: true, pluggedIn: true,
                           playing: .init(title: "Midnight City", artist: "M83", app: "Music", isPlaying: true,
                                          artwork: cover()),
                           agentsOn: true,
                           usage: [.init(tool: "claude", toolName: "Claude Code", tokens: 4_210_000, cost: 18.42,
                                         output: 180_000, cached: 3_640_000, plan: "Max 5×", planMonthly: 100, planIsAPI: false),
                                   .init(tool: "codex", toolName: "Codex", tokens: 1_150_000, cost: 4.10,
                                         output: 60_000, cached: 820_000, plan: "Plus", planMonthly: 20, planIsAPI: false)],
                           duo: DuoState(level: 0.78, ring: .charging, bolt: true, link: .wifi, bars: 1, dots: 3),
                           usageHours: [0, 0, 0, 0, 0, 0, 0, 0, 0.4, 1.8, 2.6, 3.1, 1.2, 0.6, 2.2, 3.4, 2.9, 1.6, 2.1, 0.9],
                           controls: .init(darkMode: false, micMuted: false, nightShift: true, desktopIconsHidden: false,
                                           awake: true, awakeUntil: now.addingTimeInterval(52 * 60), timerEnds: nil),
                           // `-NPOpen asleep`: asleep for 23 minutes. The address is a real one on purpose
                           // (`-NPDemoWakeAddress`, else 10.0.0.23): a simulator shares the Mac's network, so
                           // Wake Mac really knocks, and SSH on the Mac answering stands in for waking.
                           wake: .init(address: UserDefaults.standard.string(forKey: "NPDemoWakeAddress") ?? "10.0.0.23",
                                       prefix: 24, hardware: "9a:f2:93:4a:a1:40", interface: "Wi‑Fi", ports: [52144, 22],
                                       onPower: true, onBattery: false, proxies: ["Living Room", "Bedroom"],
                                       asleepSince: open == "asleep" ? now.addingTimeInterval(-23 * 60) : nil),
                           modified: now.addingTimeInterval(-40))],
            agents: [
                SyncAgent(id: "a1", tool: "claude", toolName: "Claude Code", title: "Refactor the settings panes",
                          project: "NotchApp", state: .waiting, asksPermission: true,
                          lastWords: "I'd like to run the test suite to check the migration. OK to run swift test?",
                          updated: now.addingTimeInterval(-90), macID: mac),
                SyncAgent(id: "a2", tool: "codex", toolName: "Codex", title: "Write release notes for 2.0.1",
                          project: "notch-site", state: .working, updated: now.addingTimeInterval(-372), macID: mac),
                SyncAgent(id: "a3", tool: "claude", toolName: "Claude Code", title: "Fix the flaky sync test",
                          project: "NotchSync", state: .idle, updated: now.addingTimeInterval(-1500), macID: mac),
            ]))

        sync.tasks.showDemo([
            SyncTask(title: "Standup with design", due: today(9, 30)),
            SyncTask(title: "Call the dentist", note: "Ask about Thursday", due: now.addingTimeInterval(25 * 60)),
            SyncTask(title: "Review the iOS build", link: URL(string: "https://github.com"), linkKind: "web",
                     due: today(16)),
            SyncTask(title: "Pick up dry cleaning", due: calendar.date(byAdding: .day, value: 1, to: today(12))),
            SyncTask(title: "Book flights to Lisbon", createdAt: now.addingTimeInterval(-3600)),
            SyncTask(title: "Water the plants", createdAt: now.addingTimeInterval(-7200)),
            SyncTask(title: "Reply to Sam", completedAt: now.addingTimeInterval(-1800)),
            SyncTask(title: "Renew passport photo", completedAt: now.addingTimeInterval(-5000)),
        ])

        sync.note.showDemo("""
        Ideas for the launch post
        - lead with the Duo
        - short clip of Ramble
        - mention it's end-to-end encrypted

        Groceries: oat milk, lemons, coffee
        """)

        sync.drops.showDemo([
            DropStore.Received(url: URL(fileURLWithPath: "/tmp/Screenshot 2026-12-02 at 14.10.png"), date: now.addingTimeInterval(-300)),
            DropStore.Received(url: URL(fileURLWithPath: "/tmp/Invoice 2026-118.pdf"), date: now.addingTimeInterval(-7200)),
        ], sending: [SyncDrop(name: "Photo 2026-12-02.heic", size: 2_400_000, toMac: true, macID: mac)])
        sync.library.showDemo(clips: [
            SyncClip(id: UUID(), isLink: true, text: "https://developer.apple.com/design/human-interface-guidelines",
                     date: now.addingTimeInterval(-120), pinned: false, app: "Safari", macID: mac),
            SyncClip(id: UUID(), isLink: false, text: "Let's move the review to Thursday at 3, if that works for everyone.",
                     date: now.addingTimeInterval(-900), pinned: true, app: "Slack", macID: mac),
            SyncClip(id: UUID(), isLink: false, text: "#FF6B4A",
                     date: now.addingTimeInterval(-600), pinned: false, app: "Figma", macID: mac),
            SyncClip(id: UUID(), isLink: false, text: "sam@example.com",
                     date: now.addingTimeInterval(-1800), pinned: false, app: "Mail", macID: mac),
            SyncClip(id: UUID(), isLink: false, text: "#1E2A44",
                     date: now.addingTimeInterval(-2400), pinned: false, app: "Figma", macID: mac),
            SyncClip(id: UUID(), isLink: false, text: "$1,249.00",
                     date: now.addingTimeInterval(-5000), pinned: false, app: "Numbers", macID: mac),
            SyncClip(id: UUID(), isLink: false, text: "brew install xcodegen && cd iOS && xcodegen",
                     date: now.addingTimeInterval(-3600), pinned: false, app: "Terminal", macID: mac),
            SyncClip(id: UUID(), isLink: false, text: "1 Infinite Loop, Cupertino",
                     date: now.addingTimeInterval(-8000), pinned: false, app: "Maps", macID: mac),
        ], chats: [
            SyncChat(id: UUID(), title: "Trip ideas for March", updated: now.addingTimeInterval(-4000),
                     lines: [.init(user: true, text: "Where's warm in March?"),
                             .init(user: false, text: "Lisbon, Seville and the Canary Islands are all around 20°C.")],
                     macID: mac),
            SyncChat(id: UUID(), title: "SwiftUI glass effects", updated: now.addingTimeInterval(-90000),
                     lines: [.init(user: true, text: "How do I merge glass shapes?"),
                             .init(user: false, text: """
                             ## Merging glass
                             Wrap them in a **GlassEffectContainer** and give each a `glassEffectID`:

                             ```swift
                             GlassEffectContainer(spacing: 20) {
                                 Image(systemName: "pencil")
                                     .glassEffect()
                                     .glassEffectID("pencil", in: namespace)
                             }
                             ```

                             1. Shapes closer than `spacing` blend together.
                             2. Matching IDs morph between states.

                             > Glass can't sample other glass, so keep them in one container.
                             """)],
                     macID: mac),
        ], meetings: [
            SyncMeeting(id: UUID(), title: "Launch planning", app: "Zoom", started: now.addingTimeInterval(-7200),
                        ended: now.addingTimeInterval(-4680), notes: """
                        ## Summary
                        Agreed to ship the iPhone app to TestFlight on Friday and hold the public post until the review.

                        ## Decisions
                        - Lead the post with the Duo
                        - Keep Guide from iPhone off by default
                        """, actions: ["Sam: draft the launch post (Thursday)", "You: send the TestFlight link to the beta group"],
                        attendees: ["Sam", "Priya"],
                        transcript: "You: Shall we aim for Friday?\nSam: Friday works if the review's done.\nPriya: I'll check the build tonight.",
                        truncated: false, macID: mac),
        ])

        func event(_ title: String, _ start: Date, minutes: Double, _ color: Color, calendar: String, place: String? = nil,
                   call: Bool = false, allDay: Bool = false, birthday: Bool = false) -> CalendarStore.Event {
            CalendarStore.Event(id: title, title: title, start: start, end: start.addingTimeInterval(minutes * 60), allDay: allDay,
                                color: color, calendar: calendar, location: place, birthday: birthday,
                                call: call ? MeetingLink(url: URL(string: "https://meet.google.com/abc-defg-hij")!, service: "Meet") : nil)
        }
        let day = { (offset: Int, hour: Int, minute: Int) in
            calendar.date(byAdding: .day, value: offset, to: today(hour, minute))!
        }
        let work = Color(red: 0.98, green: 0.6, blue: 0.2), home = Color(red: 0.35, green: 0.62, blue: 1)
        let gym = Color(red: 0.75, green: 0.45, blue: 0.95)
        sync.calendar.showDemo([
            event("Alex's Birthday", calendar.startOfDay(for: now), minutes: 24 * 60, .pink, calendar: "Birthdays", allDay: true, birthday: true),
            event("Design review", now.addingTimeInterval(-20 * 60), minutes: 60, work, calendar: "Work", call: true),
            event("Lunch with Sam", today(13), minutes: 60, home, calendar: "Home", place: "Café Lisboa"),
            event("Writers meeting", today(16, 30), minutes: 90, work, calendar: "Work", place: "Room 4B"),
            event("Climbing", day(1, 18, 0), minutes: 90, gym, calendar: "Gym"),
            event("Planning", day(2, 10, 0), minutes: 60, work, calendar: "Work"),
            event("Dinner at Mia's", day(3, 19, 30), minutes: 120, home, calendar: "Home"),
            event("Release 2.1", day(4, 9, 0), minutes: 30, work, calendar: "Work"),
        ])

        let hours = (0..<12).map { i in
            let date = calendar.date(bySetting: .minute, value: 0, of: now.addingTimeInterval(Double(i) * 3600))!
            let temps: [Double] = [14, 15, 15, 14, 13, 12, 11, 10, 10, 9, 9, 8]
            let codes = [1, 2, 2, 3, 61, 61, 80, 3, 3, 2, 1, 1]
            let rain = [0, 5, 10, 30, 60, 70, 55, 20, 10, 5, 0, 0]
            let hour = calendar.component(.hour, from: date)
            return WeatherStore.Hour(date: date, code: codes[i], temp: temps[i], rain: rain[i], uv: 2, isDay: (7...16).contains(hour))
        }
        sync.weather.showDemo(WeatherStore.Report(temp: 14, feels: 13, code: 1, isDay: true, high: 16, low: 6, rainToday: 70,
                                                  humidity: 72, uv: 2, wind: 12, fahrenheit: false, hours: hours, fetched: now))

        let c1 = UUID(), r1 = UUID(), c2 = UUID(), r2 = UUID(), c3 = UUID(), r3 = UUID()
        sync.asks.showDemo(requests: [
            SyncRequest(id: r1, conversation: c1, mode: .ask, text: "PDFs I downloaded this week",
                        created: now.addingTimeInterval(-600)),
            SyncRequest(id: r2, conversation: c2, mode: .agent, text: "Compare the two cheapest flights to Lisbon in March",
                        created: now.addingTimeInterval(-60)),
            SyncRequest(id: r3, conversation: c3, mode: .guide, text: "Make an App Store Connect API key and download it",
                        created: now.addingTimeInterval(-120)),
        ], replies: [
            SyncReply(id: r1, conversation: c1, state: .done,
                      text: "Three this week:\n- **Lease renewal.pdf**, Monday\n- **Boarding pass.pdf**, Tuesday\n- **Invoice 2041.pdf**, today",
                      files: ["Lease renewal.pdf", "Boarding pass.pdf", "Invoice 2041.pdf"], macID: mac,
                      modified: now.addingTimeInterval(-590)),
            SyncReply(id: r2, conversation: c2, state: .working, stage: "Searching the web", macID: mac,
                      modified: now.addingTimeInterval(-20)),
            SyncReply(id: r3, conversation: c3, state: Demo.open == "guide-done" ? .done : .working, stage: "Click Integrations in the tabs at the top.",
                      guide: Demo.open == "guide-files"
                        ? GuideStep(number: 3, kind: .files, say: "Move this week's four receipts into the new Receipts folder.",
                                    target: "~/Desktop/Receipts", files: ["Uber Trip Receipt.pdf", "Receipt - Blue Bottle Coffee.pdf",
                                    "Invoice 2026-118 - Northwind Hosting.pdf", "Apple Store Receipt W1234567.pdf"],
                                    awaiting: true, app: "Finder", log: ["Listed 4 in ~/Downloads matching *.pdf, this week", "Made the folder ~/Desktop/Receipts"])
                        : Demo.open == "guide-done"
                        ? GuideStep(number: 10, kind: .done, say: "Created the API key “NotchApp TF” with Admin access. AuthKey_ABC123.p8 is in your Downloads folder.",
                                    image: guideScreen(), app: "Safari", log: ["Opened appstoreconnect.apple.com", "Clicked “Users and Access”", "Clicked “Integrations”"])
                        : Demo.open == "guide-ask"
                        ? GuideStep(number: 12, kind: .ask, say: "The key form isn't on screen any more. Is it open in another tab, or should I open App Store Connect's Integrations page again?",
                                    awaiting: true, image: guideScreen(), app: "Safari", log: ["Opened appstoreconnect.apple.com", "Clicked “Users and Access”"])
                        : GuideStep(number: Demo.open == "guide-risky" ? 7 : 3, kind: .click,
                                       say: Demo.open == "guide-risky" ? "Click Revoke to remove the old key." : "Click Integrations in the tabs at the top.",
                                       target: Demo.open == "guide-risky" ? "Revoke" : "Integrations", risky: Demo.open == "guide-risky",
                                       awaiting: true, image: guideScreen(), app: "Safari",
                                       log: ["Opened appstoreconnect.apple.com", "Clicked “Users and Access”"]),
                      macID: mac, modified: now.addingTimeInterval(-5)),
        ])
    }

    /// A made-up web page in a browser window, the next control outlined, as GuideRemote sends it.
    private static func guideScreen() -> Data? {
        let size = CGSize(width: 1100, height: 690)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            UIColor(white: 0.97, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.9, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: size.width, height: 56))
            for (i, color) in [UIColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                color.setFill()
                cg.fillEllipse(in: CGRect(x: 20 + CGFloat(i) * 22, y: 21, width: 14, height: 14))
            }
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 300, y: 13, width: 500, height: 30), cornerRadius: 9).fill()
            func text(_ string: String, _ point: CGPoint, size: CGFloat, weight: UIFont.Weight = .regular, color: UIColor = .black) {
                (string as NSString).draw(at: point, withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
            }
            text("example-store-connect.test/access", CGPoint(x: 420, y: 19), size: 14, color: .darkGray)
            text("Users and Access", CGPoint(x: 48, y: 92), size: 30, weight: .bold)
            let tabs = ["People", "Sandbox", "Integrations", "Shared Secret"]
            var x: CGFloat = 48
            var outline = CGRect.zero
            for tab in tabs {
                let width = (tab as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .medium)]).width
                text(tab, CGPoint(x: x, y: 152), size: 17, weight: .medium, color: tab == "People" ? .systemBlue : .darkGray)
                if tab == "Integrations" { outline = CGRect(x: x - 10, y: 144, width: width + 20, height: 38) }
                x += width + 36
            }
            UIColor(white: 0.85, alpha: 1).setFill()
            cg.fill(CGRect(x: 48, y: 190, width: size.width - 96, height: 1))
            for row in 0..<6 {
                let y = 220 + CGFloat(row) * 66
                UIColor(white: 0.82, alpha: 1).setFill()
                cg.fillEllipse(in: CGRect(x: 48, y: y, width: 40, height: 40))
                UIColor(white: 0.8, alpha: 1).setFill()
                UIBezierPath(roundedRect: CGRect(x: 104, y: y + 6, width: 180 + CGFloat(row * 23 % 90), height: 12), cornerRadius: 6).fill()
                UIColor(white: 0.88, alpha: 1).setFill()
                UIBezierPath(roundedRect: CGRect(x: 104, y: y + 26, width: 120, height: 9), cornerRadius: 4.5).fill()
            }
            let pink = UIColor(red: 1, green: 0.22, blue: 0.55, alpha: 1)
            cg.setShadow(offset: .zero, blur: 10, color: pink.cgColor)
            pink.setStroke()
            let path = UIBezierPath(roundedRect: outline, cornerRadius: 8)
            path.lineWidth = 4
            path.stroke()
        }
        return image.jpegData(compressionQuality: 0.6)
    }

    /// A made-up album cover: a sunset gradient with a sun, as JPEG, like the Mac sends.
    private static func cover() -> Data? {
        let size = CGSize(width: 120, height: 120)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.18, green: 0.1, blue: 0.42, alpha: 1).cgColor,
                          UIColor(red: 0.85, green: 0.25, blue: 0.5, alpha: 1).cgColor,
                          UIColor(red: 1, green: 0.62, blue: 0.3, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.6, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 120), options: [])
            UIColor(red: 1, green: 0.85, blue: 0.5, alpha: 0.95).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 38, y: 52, width: 44, height: 44))
            UIColor(red: 0.12, green: 0.06, blue: 0.25, alpha: 1).setFill()
            context.cgContext.fill(CGRect(x: 0, y: 84, width: 120, height: 36))
        }
        return image.jpegData(compressionQuality: 0.7)
    }
}
#endif
