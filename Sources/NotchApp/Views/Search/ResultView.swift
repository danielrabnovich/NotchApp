import SwiftUI

/// "Try…": everywhere else the request can go, Guide last. Under every result, and wherever Search is
/// stuck, slow or wrong.
struct TryMenu: View {
    let places: [SearchReroute]
    var height: CGFloat = 20
    @EnvironmentObject private var assistant: AssistantStore

    var body: some View {
        if !places.isEmpty {
            Menu {
                ForEach(places, id: \.title) { place in
                    if place == .guide { Divider() }
                    Button { assistant.reroute(to: place) } label: { Label(place.title, systemImage: place.icon) }
                        .help(place.help)
                }
            } label: {
                Text("Try…")
            }
            // The pill comes from the button style: a borderless menu drops its label's background.
            .menuStyle(.button)
            .buttonStyle(NotchPillButtonStyle(height: height))
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Try somewhere else")
            .help("Ask this somewhere else, or have Guide do it. You can also type “actually, use Guide”.")
        }
    }
}

struct ResultView: View {
    let job: AssistantStore.Job
    let accent: Color
    @Binding var excluded: Set<UUID>
    @Binding var selection: Int
    let applyPlan: (CommandPlanner.Plan) -> Void
    @EnvironmentObject private var assistant: AssistantStore

    var body: some View {
        switch job.state {
        case _ where job.meeting != nil:
            MeetingResults(job: job, id: job.meeting!, accent: accent)
        case .done where job.route == .parts:
            PartsResults(elsewhere: assistant.reroutes(for: job))
        case .running where job.route == .web && !(job.answer ?? "").isEmpty:
            // The answer streams in as it's written.
            WebResults(job: job, accent: accent, selection: $selection)
        case .running where job.route == .screen && !(job.answer ?? "").isEmpty:
            ScreenResults(job: job, accent: accent, selection: $selection)
        case .running where job.route == .help && !(job.answer ?? "").isEmpty:
            HelpResults(job: job, accent: accent, selection: $selection)
        case .running(let stage):
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                // Not sure where to look yet: the sparkle glass, until it is.
                SearchingCapsule(icon: job.route?.icon ?? "sparkle.magnifyingglass", tint: job.route?.tint)
                    .padding(.bottom, 6)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                ShimmerText(text: stage)
                Text(job.route == .web ? "Searching the web" : job.route == .files ? "Searching your Mac"
                     : job.route == .weather ? "Getting the weather" : job.route == .actions ? "Turning that into actions"
                     : job.route == .calendar ? "Reading your calendar"
                     : job.route == .notes ? "Looking in your notes"
                     : job.route == .screen ? ScreenQuestion.privacyLine
                     : job.route == .help ? "From NotchApp's guide, settings and changelog"
                     : job.route == .recall ? "Looking through what you've seen, on this Mac"
                     : job.route == .github ? "Asking GitHub"
                     : job.route == .deploys ? "Asking Vercel"
                     : job.route == .linear ? "Asking Linear"
                     : "Working out where to look")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                SlowSearch(job: job)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 10) {
                Image(systemName: job.guideCan ? "cursorarrow.rays" : "exclamationmark.triangle").font(.system(size: 20))
                    .accessibilityHidden(true)
                Text(message).font(.system(size: 13)).multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: 420)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    // Straight to the right list: "Screen Recording" is easy to confuse with Accessibility.
                    if job.route == .screen, !ScreenQuestion.hasPermission {
                        Button("Open Screen Recording Settings") { ScreenQuestion.openPrivacySettings() }
                            .buttonStyle(NotchPillButtonStyle())
                    }
                    if job.guideCan {
                        Button("Ask Guide") { assistant.reroute(to: .guide) }
                            .buttonStyle(NotchPillButtonStyle(primary: true))
                    }
                    Button("Try Again") { assistant.retry() }
                        .buttonStyle(NotchPillButtonStyle(primary: !job.guideCan))
                    TryMenu(places: assistant.reroutes(for: job), height: 26)
                }
            }
            .foregroundStyle(.white.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .done where job.route == .actions:
            if let plan = job.plan { PlanView(plan: plan, excluded: $excluded, apply: applyPlan, elsewhere: assistant.reroutes(for: job)) }
        case .done where job.route == .app:
            AppPicksView(job: job, selection: $selection)
        case .done:
            VStack(spacing: 10) {
                switch job.route {
                case .files?: FileResults(job: job, accent: accent, selection: $selection)
                case .weather?: if let report = job.weather { WeatherCard(report: report, accent: accent) }
                case .github?: if let answer = job.github { GitHubResults(answer: answer, selection: $selection) }
                case .deploys?: if let answer = job.deploys { DeploysResults(answer: answer, selection: $selection) }
                case .linear?: if let answer = job.linear { LinearResults(answer: answer, selection: $selection) }
                case .calendar?: if let answer = job.calendar { CalendarResult(answer: answer) }
                case .notes?: if let answer = job.notes { NotesResult(answer: answer) }
                case .screen?: ScreenResults(job: job, accent: accent, selection: $selection)
                case .help?: HelpResults(job: job, accent: accent, selection: $selection)
                case .recall?: if let answer = job.recall { RecallResults(answer: answer, selection: $selection) }
                default: WebResults(job: job, accent: accent, selection: $selection)
                }
                if let also = job.also { AlsoRow(job: job, also: also) }
                RouteFooter(job: job)
            }
        }
    }
}

/// "Do it in this app" when it wasn't sure, or the pick would delete or close something: the best
/// match and alternatives, to run with a click (or ↩ on the highlighted one).
private struct AppPicksView: View {
    let job: AssistantStore.Job
    @Binding var selection: Int
    @EnvironmentObject private var assistant: AssistantStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "wand.and.stars").font(.system(size: 11, weight: .semibold))
                Text(job.appPicks.first.map(AppDo.isRisky) == true ? "Check this one first, in \(job.appName ?? "the app")"
                     : "Did you mean, in \(job.appName ?? "the app")")
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.5))
            VStack(spacing: 4) {
                ForEach(Array(job.appPicks.enumerated()), id: \.offset) { i, pick in
                    Button { assistant.runAppPick(pick) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: pick.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 20)
                                .foregroundStyle(.white.opacity(0.8))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pick.title).font(.system(size: 13, weight: .semibold))
                                if let sub = pick.subtitle {
                                    Text(sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                                }
                            }
                            Spacer()
                            if i == selection {
                                Text(AppDo.isRisky(pick) ? "Run anyway" : "Run")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(AppDo.isRisky(pick) ? .orange : .white.opacity(0.8))
                                KeyCap(text: "↩")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(.white.opacity(i == selection ? 0.12 : 0.05)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { if $0 { selection = i } }
                }
            }
            Spacer(minLength: 0)
            TryMenu(places: assistant.reroutes(for: job))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Under a search that's taking a while: that it's still going, and ways out of waiting.
private struct SlowSearch: View {
    let job: AssistantStore.Job
    @EnvironmentObject private var assistant: AssistantStore
    private static let after: TimeInterval = 8
    @State private var slow = false

    var body: some View {
        HStack(spacing: 8) {
            Button("Stop") { assistant.clear() }
                .buttonStyle(NotchPillButtonStyle(height: 22))
            TryMenu(places: assistant.reroutes(for: job), height: 22)
        }
        // Its room is kept from the start, so nothing moves when it comes in.
        .opacity(slow ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: slow)
        .allowsHitTesting(slow)
        .accessibilityHidden(!slow)
        .task(id: job.id) {
            slow = false
            try? await Task.sleep(for: .seconds(max(0, Self.after - Date().timeIntervalSince(job.startedAt))))
            if !Task.isCancelled { slow = true }
        }
    }
}

/// One of the person's own things the search might mean, under an answer from somewhere else:
/// "In your calendar · Berlin wall fall · Fri, Dec 19". A click looks there instead.
private struct AlsoRow: View {
    let job: AssistantStore.Job
    let also: AssistantStore.Also
    @EnvironmentObject private var assistant: AssistantStore

    private var place: (icon: String, text: String) {
        switch also.route {
        case .calendar: ("calendar", "In your calendar")
        case .notes: ("note.text", "In your notes")
        default: ("doc", "On your Mac")
        }
    }

    var body: some View {
        Button {
            RoutingMemory.shared.record(job.query, from: job.route, to: also.route)
            assistant.run(job.query, route: also.route)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: place.icon).font(.system(size: 10.5, weight: .semibold))
                Text(place.text).foregroundStyle(.white.opacity(0.5))
                Text(also.title).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                if let detail = also.detail { Text(detail).foregroundStyle(.white.opacity(0.5)).lineLimit(1) }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.4))
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Look in your \(also.route == .files ? "files" : also.route.rawValue) instead")
    }
}

struct RouteFooter: View {
    let job: AssistantStore.Job
    @EnvironmentObject private var assistant: AssistantStore

    /// Where the answer came from.
    private var source: (icon: String, text: String) {
        switch job.route {
        case .files?: ("internaldrive", "Searched your Mac")
        case .weather?: ("cloud.sun", "Open-Meteo forecast")
        case .calendar?: ("calendar", job.calendar?.tasks.isEmpty == false ? "Your calendar and tasks" : "Your calendar")
        case .notes?: ("note.text", "Your notes and tasks")
        case .screen?: ("macwindow", job.screenIsArea ? (job.sources.isEmpty ? "Looked at the area" : "The area and the web")
                        : job.sources.isEmpty ? "Looked at your screen" : "Your screen and the web")
        case .help?: ("questionmark.circle", "NotchApp help")
        case .recall?: ("clock.arrow.circlepath", "Recall, on this Mac")
        case .github?: ("arrow.triangle.pull", GitHubService.shared.connection.login.map { "GitHub, as \($0)" } ?? "GitHub")
        case .deploys?: ("triangle.fill", VercelService.shared.connection.user.map { "Vercel, as \($0)" } ?? "Vercel")
        case .linear?: ("circle.lefthalf.filled", LinearService.shared.connection.user.map { "Linear, as \($0)" } ?? "Linear")
        case .write?: ("character.bubble", "Written by \(AppSettings.shared.modelName(for: job.actionTitle == nil ? .search : .text))")
        case .web? where job.fromKnowledge: ("sparkle", "From \(KnownAnswer.modelName), no web search")
        default: ("globe", "Searched the web")
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: source.icon)
                .foregroundStyle(job.route?.tint ?? .white.opacity(0.5))
            Text(job.note ?? source.text)
                .help(job.note == nil ? "" : source.text)
            // With a list showing, its header says this instead.
            if job.findingMore, job.files.count < 2 {
                Text("·")
                SearchingCapsule(height: 9)
                Text("finding more")
                    .transition(.opacity)
            }
            // What an action wrote (a summary, a drafted reply) is for copying; searching the web for
            // its hidden instruction instead wouldn't mean anything.
            // What to do next, as buttons rather than faint links: the suggested next step in the
            // accent colour, the others plain, so they read over the glass and anything behind it.
            if let next = job.followUpTitle, job.state == .done {
                Button(next) { assistant.runFollowUp() }
                    .buttonStyle(NotchPillButtonStyle(primary: true, height: 20))
                    .padding(.leading, 4)
            }
            if ChatStore.canContinue(job) {
                Button("Follow Up") { ChatWindow.shared.open(from: job) }
                    .buttonStyle(NotchPillButtonStyle(primary: job.followUpTitle == nil, height: 20))
                    .padding(.leading, job.followUpTitle == nil ? 4 : 0)
                    .help("Keep talking about this answer in a chat window (⌘↩). Type a follow-up first to ask it there.")
            }
            if job.route == .write || job.actionTitle != nil, let answer = job.answer, job.state == .done {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer, forType: .string)
                    Haptics.tap()
                }
                .buttonStyle(NotchPillButtonStyle(height: 20))
            } else if job.fromKnowledge, job.state == .done {
                Button("Search the Web") { assistant.run(job.query, route: .web) }
                    .buttonStyle(NotchPillButtonStyle(height: 20))
                    .padding(.leading, (job.followUpTitle == nil) && !ChatStore.canContinue(job) ? 4 : 0)
                    .help("Check this with a web search and sources")
            } else if job.route != .calendar, job.actionTitle == nil {
                Button(job.route == .web || job.route == .notes ? "Search My Files" : "Search the Web") {
                    assistant.switchRoute()
                }
                .buttonStyle(NotchPillButtonStyle(height: 20))
                .padding(.leading, (job.followUpTitle == nil || job.state != .done) && !ChatStore.canContinue(job) ? 4 : 0)
            }
            TryMenu(places: assistant.reroutes(for: job))
            Spacer()
            if !assistant.aiAvailable(for: .search) && job.route != .weather && job.route != .recall && DevResultsInfo.links(job) == nil && assistant.pullingModel == nil {
                if case .modelMissing = assistant.status {
                    Text(job.route == .web ? "AI writes answers from these ·" : "AI picks the best match ·")
                    DownloadModelMenu()
                } else {
                    Button("Set Up a Model…") { SettingsWindowController.shared.show(pane: .models) }
                        .buttonStyle(NotchPillButtonStyle(height: 20))
                        .help(job.route == .web ? "With a model, Search writes an answer from these pages" : "With a model, Search picks the best match")
                }
            } else if job.route == .recall, !(job.recall?.hits.isEmpty ?? true) {
                KeyHints(hints: [("↑↓", nil), ("↩", "open"), ("⌘Y", "preview")])
            } else if let links = DevResultsInfo.links(job), !links.isEmpty {
                KeyHints(hints: (links.count > 1 ? [("↑↓", nil)] : []) + [("↩", job.github?.choices == true ? "show" : "open"), ("⌘K", "actions")])
            } else if job.route == .files, !job.files.isEmpty {
                KeyHints(hints: job.files.count > 1 ? [("↑↓", nil), ("↩", "open"), ("⌘Y", "preview")]
                                                    : [("↩", "open"), ("⌘Y", "preview")])
            } else if job.route != .weather && job.route != .calendar && !job.sources.isEmpty {
                KeyHints(hints: [("↑↓", nil), ("↩", "open")])
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.5))
    }
}

/// Small keycaps with what each does, for the keyboard shortcuts over results.
private struct KeyHints: View {
    let hints: [(key: String, action: String?)]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(hints, id: \.key) { hint in
                HStack(spacing: 3) {
                    KeyCap(text: hint.key)
                    if let action = hint.action { Text(action) }
                }
            }
        }
    }
}
