import NotchDesign
import SwiftUI

// Colours that say what something is at a glance: where an answer came from, what a command does.
// The same few hues mean the same things everywhere (red for the calendar, orange for timers…).

extension AssistantStore.Route {
    var tint: Color {
        switch self {
        case .web: Color(red: 0.35, green: 0.65, blue: 1)
        case .files: .cyan
        case .weather: .yellow
        case .actions: .green
        case .calendar: Color(red: 1, green: 0.4, blue: 0.4)
        case .notes: Color(red: 1, green: 0.82, blue: 0.3)
        case .screen: .purple
        case .help: .mint
        case .recall: .indigo
        case .write: .orange
        case .app: .teal
        case .github: Color(red: 0.3, green: 0.8, blue: 0.45)
        case .deploys: .white
        case .linear: Color(red: 0.45, green: 0.5, blue: 0.95)
        case .parts: Color(red: 1, green: 0.62, blue: 0.25)
        }
    }

    /// Where it's looking, as a symbol: in the bar beside its answer, and while it searches.
    var icon: String {
        switch self {
        case .files: "doc.text.magnifyingglass"
        case .web: "globe"
        case .weather: "cloud.sun"
        case .actions: "sparkles"
        case .calendar: "calendar"
        case .notes: "note.text"
        case .screen: "macwindow"
        case .help: "questionmark.circle"
        case .recall: "clock.arrow.circlepath"
        case .write: "character.bubble"
        case .app: "wand.and.stars"
        case .github: "arrow.triangle.pull"
        case .deploys: "triangle.fill"
        case .linear: "circle.lefthalf.filled"
        case .parts: "cart"
        }
    }
}

extension Command {
    /// The colour of what this command does, or nil for plain navigation (opening a page, a link).
    var tint: Color? {
        switch action {
        case .addTasks, .completeTask: .green
        case .appendNote: Color(red: 1, green: 0.82, blue: 0.3)
        case .startTimer, .startPomodoro, .startStopwatch, .pauseTimer, .resumeTimer, .stopTimer: .orange
        case .keepAwake, .stopKeepAwake: .teal
        case .toggleDarkMode, .toggleNightShift: .indigo
        case .toggleWiFi, .speedTest, .flushDNS, .downloadMedia: Color(red: 0.35, green: 0.65, blue: 1)
        case .toggleMic, .setVolume, .media: .pink
        case .setBrightness: .yellow
        case .createEvent, .moveEvent: Color(red: 1, green: 0.4, blue: 0.4)
        case .quitApp, .deleteEvent, .emptyTrash, .uninstall, .stopPort, .lockScreen, .power: .red
        case .screenshot, .pickColor, .copyText, .copyClip: .purple
        case .translate, .askLanguage, .transformClipboard, .aiCommand, .askScreen, .planFromScreen: .orange
        case .window: .cyan
        default: nil
        }
    }
}

extension ClipboardHistory.Clip.Kind? {
    /// Links blue, pictures purple, files cyan; text (and everything) stays white.
    var tint: Color? {
        switch self {
        case .link?: Color(red: 0.35, green: 0.65, blue: 1)
        case .image?: .purple
        case .files?: .cyan
        default: nil
        }
    }
}

extension WeatherReport {
    /// A temperature's colour: cold blue through mild green-yellow to hot red (judged in Celsius),
    /// the same as on the phone.
    func tint(_ temp: Double) -> Color { WeatherLook.tint(temp, fahrenheit: unit.uppercased().contains("F")) }

    /// The colour a sky gives off: sunny gold, rainy blue, stormy violet, grey for cloud and fog.
    static func glow(_ code: Int) -> Color {
        switch code {
        case 0, 1: .yellow
        case 2: .orange
        case 51...67, 80...82: .blue
        case 71...77, 85, 86: .cyan
        case 95...99: .purple
        default: .gray
        }
    }
}

/// A day's low-to-high, as a short bar placed within the days' range and coloured cold to hot.
struct TempRange: View {
    let report: WeatherReport
    let low: Double
    let high: Double
    let coldest: Double
    let warmest: Double
    var width: CGFloat = 26

    var body: some View {
        let span = max(warmest - coldest, 1)
        let from = CGFloat((low - coldest) / span) * width
        let to = CGFloat((high - coldest) / span) * width
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.1))
            Capsule()
                .fill(LinearGradient(colors: [report.tint(low), report.tint(high)], startPoint: .leading, endPoint: .trailing))
                .frame(width: max(to - from, 4))
                .offset(x: min(from, width - 4))
        }
        .frame(width: width, height: 4)
    }
}
