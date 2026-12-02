import NotchSync
import SwiftUI

/// Your day, as the notch's Home shows it: the month and the days ahead (today in red, dots in the
/// colours of each day's calendars), the weather, today's events, then the tasks. Tap a day to see
/// it (and to add tasks for it); hold an event or a task for everything you can do with it.
struct TodayView: View {
    @Environment(TaskList.self) private var list
    @Environment(SyncCenter.self) private var sync
    @Environment(CalendarStore.self) private var calendar
    @Environment(WeatherStore.self) private var weather
    @Environment(NoteStore.self) private var note
    @State private var openNote = false
    @AppStorage("showForecast") private var showForecast = false
    @AppStorage("todayInviteDismissed") private var inviteDismissed = false
    @Environment(\.scenePhase) private var phase
    @State private var draft = ""
    @State private var editing: SyncTask?
    @State private var rambling = false
    /// A day picked in the week strip: the list shows what's due then, and new tasks go there.
    @State private var day: Date?
    /// A due date picked from the chips over the field, for the next task.
    @State private var preset: DuePreset?
    @State private var toast: UndoToast?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollViewReader { proxy in
        List {
            WeekHeader(tasks: list.tasks, open: list.open.count, done: list.done.count, selected: $day,
                       calendar: calendar, weather: weather.report, showForecast: $showForecast)
                // No top inset: the title sits where Mac's and Ask's do (their pages are scroll views).
                .listRowInsets(EdgeInsets(top: 0, leading: NP.side, bottom: 14, trailing: NP.side))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if showForecast, day == nil, let report = weather.report {
                ForecastPanel(report: report)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .listRowInsets(EdgeInsets(top: 0, leading: NP.side, bottom: 14, trailing: NP.side))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if showInvite {
                TodayInvite {
                    Task {
                        await calendar.request()
                        weather.request()
                        withAnimation(.snappy) { inviteDismissed = true }
                    }
                } dismiss: {
                    withAnimation(.snappy) { inviteDismissed = true }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: NP.side, bottom: 14, trailing: NP.side))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            if let day {
                dayBanner(day)
            }

            if !birthdays.isEmpty {
                BirthdayLine(names: birthdays.map(\.title))
                    .listRowInsets(EdgeInsets(top: 4, leading: NP.side, bottom: 8, trailing: NP.side))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(events) { event in eventRow(event) }
            if !events.isEmpty && !shown.isEmpty {
                Header("To do", detail: "\(shown.count)")
                    .padding(.top, 16)
                    .listRowInsets(EdgeInsets(top: 0, leading: NP.side, bottom: 2, trailing: NP.side))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if shown.isEmpty && events.isEmpty && (day != nil || list.done.isEmpty) {
                emptyState
            }
            ForEach(shown) { task in row(task) }

            // The notch's note, under the day's tasks as on the Mac's Home: tap to write in it.
            if day == nil {
                Header("Note", detail: noteDetail, chevron: true) { openNote = true }
                    .padding(.top, 16)
                    .listRowInsets(EdgeInsets(top: 0, leading: NP.side, bottom: 8, trailing: NP.side))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                NoteCard(text: note.text) {
                    Haptics.tap()
                    openNote = true
                }
                .id("note")
                .listRowInsets(EdgeInsets(top: 0, leading: NP.side, bottom: 4, trailing: NP.side))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            if day == nil && !list.done.isEmpty {
                Header("Done today", detail: "Clear") { clearDone() }
                    .padding(.top, 16)
                    .listRowInsets(EdgeInsets(top: 0, leading: NP.side, bottom: 2, trailing: NP.side))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                ForEach(list.done) { task in row(task) }
            }
        }
        .listStyle(.plain)
        .onAppear {
            #if DEBUG
            if Demo.open == "note" { openNote = true }
            if Demo.open == "bottom" { Task { try? await Task.sleep(for: .milliseconds(400)); proxy.scrollTo("note", anchor: .center) } }
            #endif
        }
        }
        .scrollContentBackground(.hidden)
        .background(NP.background)
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            calendar.reload()
            weather.refreshIfStale()
            await sync.syncNow()
        }
        .animation(.snappy, value: list.tasks)
        .animation(.snappy, value: day)
        .animation(.snappy, value: calendar.events)
        .animation(.snappy, value: showForecast)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $openNote) { NotesView() }
        .sheet(item: $editing) { TaskEditor(task: $0).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $rambling) { RambleSheet().presentationDetents([.large]) }
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active, AppGroup.defaults.bool(forKey: AppGroup.focusAddKey) {
                AppGroup.defaults.removeObject(forKey: AppGroup.focusAddKey)
                typing = true
            }
        }
        .onChange(of: day) { _, _ in preset = nil }
    }

    private var noteDetail: String? {
        let words = note.text.split { $0.isWhitespace || $0.isNewline }.count
        return words == 0 ? nil : "\(words) word\(words == 1 ? "" : "s")"
    }

    private var showInvite: Bool {
        !inviteDismissed && day == nil && (calendar.access == .unknown || weather.access == .unknown)
    }

    /// The day on show: the one picked, else today.
    private var shownDay: Date { day ?? Calendar.current.startOfDay(for: .now) }

    /// A picked day that's still ahead (new tasks go there; a day gone by takes none).
    private var futureDay: Date? { day.flatMap { $0 >= Calendar.current.startOfDay(for: .now) ? $0 : nil } }

    /// The day's events: today's from now on (and all-day ones), or all of a picked day's.
    private var events: [CalendarStore.Event] {
        let now = Date()
        return calendar.events(on: shownDay).filter { !$0.birthday && (day != nil || $0.allDay || $0.end > now) }
    }

    private var birthdays: [CalendarStore.Event] { calendar.events(on: shownDay).filter(\.birthday) }

    private func eventRow(_ event: CalendarStore.Event) -> some View {
        Button {
            Haptics.tap()
            CalendarStore.open(event)
        } label: {
            EventRow(event: event, day: shownDay)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 12, leading: NP.side, bottom: 12, trailing: NP.side))
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(NP.hairline)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 49 }
        .contextMenu { EventMenu(event: event) }
    }

    /// The open tasks, or the picked day's.
    private var shown: [SyncTask] {
        guard let day else { return list.open }
        return list.open.filter { $0.due.map { Calendar.current.isDate($0, inSameDayAs: day) } == true }
    }

    private func dayBanner(_ day: Date) -> some View {
        HStack {
            Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.headline)
            Spacer()
            Button("Show All") {
                Haptics.select()
                self.day = nil
            }
            .font(.subheadline.weight(.medium))
        }
        .padding(.bottom, 4)
        .listRowInsets(EdgeInsets(top: 0, leading: NP.side + 2, bottom: 6, trailing: NP.side + 2))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let day, futureDay == nil {
                Text("Nothing on \(day.formatted(.dateTime.weekday(.wide)))").font(.headline)
                Text("No events, and nothing was due.").font(.subheadline).foregroundStyle(.secondary)
            } else if let day {
                Text("Nothing on \(day.formatted(.dateTime.weekday(.wide)))").font(.headline)
                Text("Anything you add now is due then, at five.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Nothing for today").font(.headline)
                Text("Type below. “Call mom 5pm” sets a time. Or tap the waveform and say everything on your mind.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
        .listRowInsets(EdgeInsets(top: 0, leading: NP.side + 2, bottom: 0, trailing: NP.side))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func row(_ task: SyncTask) -> some View {
        TaskRow(task: task, toggle: { toggle(task) }, edit: { editing = task })
            .listRowInsets(EdgeInsets(top: 12, leading: NP.side, bottom: 12, trailing: NP.side))
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(NP.hairline)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 49 }
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(task) }
            }
            .swipeActions(edge: .leading) {
                Button(task.isDone ? "Not Done" : "Done", systemImage: task.isDone ? "arrow.uturn.backward" : "checkmark") {
                    toggle(task)
                }
                .tint(NP.calm)
            }
            .contextMenu {
                TaskMenu(task: task, toggle: { toggle(task) }, edit: { editing = task },
                         setDue: { due in
                             Haptics.select()
                             list.setDue(task.id, due)
                         },
                         delete: { delete(task) })
            } preview: {
                TaskPreview(task: task)
            }
    }

    // MARK: Actions

    private func toggle(_ task: SyncTask) {
        task.isDone ? Haptics.tap() : Haptics.success()
        list.toggle(task.id)
    }

    private func delete(_ task: SyncTask) {
        Haptics.remove()
        list.delete(task.id)
        show(UndoToast(text: "Deleted “\(task.title)”") { list.restore(task) })
    }

    private func clearDone() {
        let cleared = list.clearDone()
        guard !cleared.isEmpty else { return }
        Haptics.remove()
        show(UndoToast(text: cleared.count == 1 ? "Cleared 1 task" : "Cleared \(cleared.count) tasks") { list.restore(cleared) })
    }

    private func show(_ toast: UndoToast) {
        withAnimation(.snappy) { self.toast = toast }
        let id = toast.id
        Task {
            try? await Task.sleep(for: .seconds(4))
            if self.toast?.id == id { withAnimation(.snappy) { self.toast = nil } }
        }
    }

    private func add(_ entry: String) {
        let (title, parsed) = DueDates.extract(from: entry)
        let due = parsed ?? preset?.date ?? futureDay.map(DuePreset.fivePM(on:))
        list.add(title: parsed == nil ? entry : title, due: due)
        Haptics.send()
        preset = nil
    }

    // MARK: Bottom bar

    private var detectedDue: Date? { draft.isEmpty ? nil : DueDates.extract(from: draft).due }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let toast {
                Toast(text: toast.text, symbol: "trash", action: ("Undo", {
                    toast.undo()
                    withAnimation(.snappy) { self.toast = nil }
                }))
                .frame(maxWidth: .infinity)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let due = detectedDue {
                dueLabel(due, symbol: "clock")
            } else if typing {
                presetChips
            } else if let day = futureDay {
                dueLabel(DuePreset.fivePM(on: day), symbol: "calendar")
            }
            addField
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .animation(.snappy, value: detectedDue)
        .animation(.snappy, value: typing)
        .animation(.snappy, value: preset)
    }

    private func dueLabel(_ due: Date, symbol: String) -> some View {
        Label(DuePreset.describe(due), systemImage: symbol)
            .font(.footnote.weight(.semibold)).foregroundStyle(NP.now)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .glassEffect(.regular, in: .capsule)
            .transition(.blurReplace)
    }

    /// When the next task is due, in one tap: a typed date still wins.
    private var presetChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(DuePreset.quick, id: \.self) { option in
                        let on = preset == option
                        Button {
                            Haptics.select()
                            preset = on ? nil : option
                        } label: {
                            Label(option.title, systemImage: option.symbol)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(on ? NP.now : .primary)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(on ? .regular.tint(NP.now.opacity(0.25)).interactive() : .regular.interactive(), in: .capsule)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// Messages' field, as everywhere: the button inside adds the task (and the keyboard stays up
    /// for the next one); empty, it's Ramble, or puts the keyboard away while typing. Return
    /// still adds the task, as in Reminders: a task is one line.
    private var addField: some View {
        MessageField(placeholder: futureDay.map { "New task for \($0.formatted(.dateTime.weekday(.wide)))" } ?? "New task, like “call mom 5pm”",
                     text: $draft, focus: $typing, surface: .glass,
                     idle: typing ? .init(symbol: "keyboard.chevron.compact.down", label: "Hide keyboard") { typing = false }
                                  : .init(symbol: "waveform", label: "Ramble") { rambling = true }) {
            let entry = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            draft = ""
            if !entry.isEmpty { add(entry) }
        }
        .onChange(of: draft) { _, text in
            guard text.contains("\n") else { return }
            let entry = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            draft = ""
            if entry.isEmpty { typing = false } else { add(entry) }
        }
    }
}

/// The note's first lines, as the Mac's Home card shows it; empty, an invitation to write.
private struct NoteCard: View {
    let text: String
    let open: () -> Void

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                GlyphTile(symbol: "note.text", color: NP.note, size: 30)
                Text(trimmed.isEmpty ? "Jot something down. It's in your Mac's notch too." : trimmed)
                    .font(.callout.monospaced())
                    .foregroundStyle(trimmed.isEmpty ? .secondary : .primary)
                    .lineLimit(6)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 5)
            }
            .padding(NP.padding)
            .background(NP.panel, in: .rect(cornerRadius: NP.radius, style: .continuous))
            .contentShape(.rect(cornerRadius: NP.radius))
        }
        .buttonStyle(.pressable)
        .contextMenu {
            if !trimmed.isEmpty {
                Button("Copy All", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = text
                    Haptics.success()
                }
                ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
    }
}

private struct UndoToast: Equatable {
    let id = UUID()
    let text: String
    let undo: () -> Void
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

// MARK: - Due dates in one tap

/// The due dates offered in a tap: over the field while typing, and in a task's hold menu.
enum DuePreset: Hashable {
    case later, evening, tomorrow, weekend, nextWeek

    static let quick: [DuePreset] = [.later, .evening, .tomorrow, .nextWeek]
    static let menu: [DuePreset] = [.later, .evening, .tomorrow, .weekend, .nextWeek]

    var title: String {
        switch self {
        case .later: "In 3 Hours"
        case .evening: "This Evening"
        case .tomorrow: "Tomorrow"
        case .weekend: "This Weekend"
        case .nextWeek: "Next Week"
        }
    }

    var symbol: String {
        switch self {
        case .later: "clock"
        case .evening: "moon"
        case .tomorrow: "sunrise"
        case .weekend: "sofa"
        case .nextWeek: "calendar"
        }
    }

    var date: Date {
        let calendar = Calendar.current
        let now = Date()
        switch self {
        case .later:
            // On the next quarter hour, three hours from now.
            let later = now.addingTimeInterval(3 * 3600)
            let minute = calendar.component(.minute, from: later)
            return calendar.date(byAdding: .minute, value: (15 - minute % 15) % 15, to: later)
                .flatMap { calendar.date(bySetting: .second, value: 0, of: $0) } ?? later
        case .evening:
            let six = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now)!
            return six > now ? six : calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now)!
        case .tomorrow:
            return calendar.date(byAdding: .day, value: 1, to: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!)!
        case .weekend:
            let saturday = calendar.nextDate(after: now, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime)!
            return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: saturday)!
        case .nextWeek:
            let monday = calendar.nextDate(after: now, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)!
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: monday)!
        }
    }

    /// A day from the week strip, at five (as "by Friday" means on the Mac); today, if that's
    /// past, an hour from now.
    static func fivePM(on day: Date) -> Date {
        let five = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: day)!
        return five > Date() ? five : Date().addingTimeInterval(3600)
    }

    /// "Today · 17:00", "Tomorrow · 09:00", "Saturday · 10:00".
    static func describe(_ date: Date) -> String {
        let calendar = Calendar.current
        let day: String
        if calendar.isDateInToday(date) { day = "Today" }
        else if calendar.isDateInTomorrow(date) { day = "Tomorrow" }
        else if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: date).day, days < 7 {
            day = date.formatted(.dateTime.weekday(.wide))
        } else {
            day = date.formatted(.dateTime.day().month(.abbreviated))
        }
        return day + " · " + date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Header

/// The notch's calendar header: a heavy month, then the days rolling ahead from yesterday, today in
/// red, the weekend brighter, dots in the colours of each day's calendars (and the "now" orange for
/// tasks due). The weather sits on the right, as it does beside the Mac's calendar.
private struct WeekHeader: View {
    let tasks: [SyncTask]
    let open: Int
    let done: Int
    @Binding var selected: Date?
    let calendar: CalendarStore
    let weather: WeatherStore.Report?
    @Binding var showForecast: Bool

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let days = (-1..<6).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(title: (selected ?? today).formatted(.dateTime.month(.abbreviated)), subtitle: subtitle) {
                if let weather {
                    WeatherBadge(report: weather, open: $showForecast)
                } else if open + done > 0 {
                    ZStack {
                        Ring(value: Double(done) / Double(open + done), color: NP.calm, width: 5)
                        if open == 0 {
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(NP.calm)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .animation(.snappy, value: done)
                    .accessibilityLabel("\(done) of \(open + done) done")
                }
            }
            HStack(spacing: 4) {
                ForEach(days, id: \.self) { day in
                    dayCell(day, today: today)
                }
            }
        }
    }

    private var subtitle: String {
        let next = calendar.events(on: .now).first { !$0.allDay && !$0.birthday && $0.end > .now }
        let tasks = open == 0 ? (done == 0 ? "All clear" : "All done") : "\(open) to do\(done > 0 ? " · \(done) done" : "")"
        guard let next, selected == nil else { return tasks }
        // The next event first, as the notch leads with it; the tasks after it, briefly.
        let when = next.start <= .now ? "now" : "at \(next.start.formatted(date: .omitted, time: .shortened))"
        return "\(next.title) \(when)" + (open > 0 ? " · \(open) to do" : "")
    }

    private func dayCell(_ day: Date, today: Date) -> some View {
        let cal = Calendar.current
        let isToday = day == today
        let isPast = day < today
        let weekend = cal.isDateInWeekend(day)
        let isSelected = selected.map { cal.isDate($0, inSameDayAs: day) } ?? false
        // The 1st of a month that isn't today's: its name over the date, so "Dec" doesn't head January.
        let newMonth = !isToday && cal.component(.day, from: day) == 1
        return Button {
            Haptics.select()
            selected = (isToday || isSelected) ? nil : day
        } label: {
            VStack(spacing: 5) {
                Text(isToday ? day.formatted(.dateTime.weekday(.abbreviated)).uppercased()
                     : newMonth ? day.formatted(.dateTime.month(.abbreviated)).uppercased()
                     : day.formatted(.dateTime.weekday(.narrow)))
                    .font(.system(size: 11, weight: newMonth || isToday ? .heavy : .semibold))
                    .foregroundStyle(newMonth ? AnyShapeStyle(NP.today.opacity(0.85))
                                     : isToday || isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: isToday ? 24 : 21, weight: isToday ? .bold : weekend ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(isToday ? AnyShapeStyle(NP.today)
                                     : isPast ? AnyShapeStyle(.tertiary)
                                     : weekend || isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.62)))
                    .frame(height: 26)
                HStack(spacing: 3) {
                    let dots = dots(on: day)
                    ForEach(dots.indices, id: \.self) { i in
                        Circle().fill(dots[i]).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
                .opacity(isPast ? 0.45 : 1)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(isSelected ? NP.panel : .clear, in: .rect(cornerRadius: NP.innerRadius, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(0.92))
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month()))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Up to three: the day's calendars first, then the orange of a task due.
    private func dots(on day: Date) -> [Color] {
        var colors = Array(calendar.colors(on: day).prefix(3))
        let due = tasks.contains { !$0.isDone && $0.due.map { Calendar.current.isDate($0, inSameDayAs: day) } == true }
        if due, colors.count < 3 { colors.append(NP.now) }
        return colors
    }
}

// MARK: - Rows

/// A task, the way the notch lists an event: a coloured bar when it has a time, "Now" when it's
/// close, the time on the right.
private struct TaskRow: View {
    let task: SyncTask
    let toggle: () -> Void
    let edit: () -> Void

    var body: some View {
        // Centred on the row, as an event's glyph is: with a second line the circle and the time
        // sit in the middle of both, not beside the title.
        HStack(alignment: .center, spacing: 14) {
            Button(action: toggle) {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(task.isDone ? AnyShapeStyle(NP.calm) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: task.isDone)
                    .frame(width: 22, height: 22)
                    .contentShape(.rect.inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isDone ? "Mark as not done" : "Mark as done")

            Button(action: edit) {
                HStack(alignment: .center, spacing: 10) {
                    // Every row keeps the bar's room, so titles line up whether or not there's a time.
                    Capsule()
                        .fill(task.isDone ? Color.clear : task.due.map { $0 < .now ? NP.today : NP.now } ?? .clear)
                        .frame(width: 3)
                        .padding(.vertical, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.title)
                            .font(.body.weight(.medium))
                            .strikethrough(task.isDone, color: .secondary)
                            .foregroundStyle(task.isDone ? .secondary : .primary)
                        if let subtitle = TaskText.subtitle(task) {
                            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if let due = task.due, !task.isDone { TimeLabel(due: due) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct TimeLabel: View {
    let due: Date

    var body: some View {
        let minutes = due.timeIntervalSinceNow / 60
        if minutes < 0 {
            Text(due, format: .dateTime.hour().minute()).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(NP.today)
        } else if minutes < 60 {
            Text("Now").font(.subheadline.weight(.bold)).foregroundStyle(NP.now)
        } else if Calendar.current.isDateInToday(due) {
            Text(due, format: .dateTime.hour().minute()).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

enum TaskText {
    static func subtitle(_ task: SyncTask) -> String? {
        var parts: [String] = []
        if let due = task.due, !task.isDone, !Calendar.current.isDateInToday(due) {
            parts.append(due.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
        }
        if let note = task.note, !note.isEmpty, note != task.title { parts.append(note) }
        if let link = linkText(task) { parts.append(link) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func linkText(_ task: SyncTask) -> String? {
        guard let kind = task.linkKind else { return nil }
        return kind == "web" ? (task.link?.host(percentEncoded: false) ?? "Link") : kind == "email" ? "Email on your Mac" : "File on your Mac"
    }
}

/// What holding a task offers.
private struct TaskMenu: View {
    let task: SyncTask
    let toggle: () -> Void
    let edit: () -> Void
    let setDue: (Date?) -> Void
    let delete: () -> Void

    var body: some View {
        Button(task.isDone ? "Mark as Not Done" : "Mark as Done",
               systemImage: task.isDone ? "arrow.uturn.backward.circle" : "checkmark.circle", action: toggle)
        Button("Edit", systemImage: "pencil", action: edit)
        if !task.isDone {
            Menu {
                ForEach(DuePreset.menu, id: \.self) { preset in
                    Button {
                        setDue(preset.date)
                    } label: {
                        Label(preset.title, systemImage: preset.symbol)
                        Text(DuePreset.describe(preset.date))
                    }
                }
                if task.due != nil {
                    Divider()
                    Button("No Due Date", systemImage: "calendar.badge.minus") { setDue(nil) }
                }
            } label: {
                Label(task.due == nil ? "Add Due Date" : "Change Due Date", systemImage: "calendar.badge.clock")
            }
        }
        Divider()
        Button("Copy", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = task.title
            Haptics.success()
        }
        if task.linkKind == "web", let link = task.link {
            Link(destination: link) { Label("Open Link", systemImage: "safari") }
            ShareLink(item: link, subject: Text(task.title)) { Label("Share", systemImage: "square.and.arrow.up") }
        } else {
            ShareLink(item: task.title) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}

/// The card a held task lifts into: everything about it at a glance.
private struct TaskPreview: View {
    let task: SyncTask

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(task.isDone ? AnyShapeStyle(NP.calm) : AnyShapeStyle(.tertiary))
                Text(task.title).font(.title3.weight(.semibold))
                    .strikethrough(task.isDone, color: .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let due = task.due {
                Label(DuePreset.describe(due), systemImage: "clock")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(due < .now && !task.isDone ? NP.today : NP.now)
            }
            if let note = task.note, !note.isEmpty {
                Text(note).font(.body).foregroundStyle(.secondary).lineLimit(6)
            }
            if let link = TaskText.linkText(task) {
                Label(link, systemImage: task.linkKind == "web" ? "link" : task.linkKind == "email" ? "envelope" : "doc")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let done = task.completedAt {
                Text("Done \(done.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.tertiary)
            } else {
                Text("Added \(task.createdAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(20)
        .frame(width: 320, alignment: .leading)
        .background(NP.panel)
    }
}
