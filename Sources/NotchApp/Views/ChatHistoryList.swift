import AppKit
import SwiftUI

/// Earlier chats, in the chat window in place of the conversation: by day, each on one line with how
/// its answer starts. Type to search, ↑ ↓ and ↩ to open one, Esc to go back.
struct ChatHistoryList: View {
    let gutter: CGFloat
    let fieldRadius: CGFloat
    @EnvironmentObject private var chat: ChatStore
    @State var query = ""
    @State var selected: UUID?
    @State var clearing = false
    @FocusState private var focused: Bool

    private var days: [(title: String, chats: [ChatStore.Saved])] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        return ChatStore.days(chat.history.filter { $0.matches(words) })
    }

    var body: some View {
        let days = days
        let order = days.flatMap(\.chats)
        VStack(spacing: 0) {
            search(order)
            if order.isEmpty { nothing } else { list(days) }
            if !chat.history.isEmpty { footer }
        }
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selected = nil }
    }

    private func search(_ order: [ChatStore.Saved]) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
            TextField("Search chats", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit { if let pick = order.first(where: { $0.id == selected }) ?? (query.isEmpty ? nil : order.first) { chat.open(pick) } }
                .onKeyPress(.downArrow) { move(1, in: order) }
                .onKeyPress(.upArrow) { move(-1, in: order) }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.4))
                    .named("Clear search")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: fieldRadius * 2)
        .background(RoundedRectangle(cornerRadius: fieldRadius, style: .circular).fill(.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: fieldRadius, style: .circular).strokeBorder(.white.opacity(focused ? 0.18 : 0.08), lineWidth: 0.5))
        .padding(.horizontal, gutter)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func move(_ step: Int, in order: [ChatStore.Saved]) -> KeyPress.Result {
        guard !order.isEmpty else { return .ignored }
        let now = order.firstIndex { $0.id == selected }
        selected = order[min(max(now.map { $0 + step } ?? 0, 0), order.count - 1)].id
        return .handled
    }

    private func list(_ days: [(title: String, chats: [ChatStore.Saved])]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(days, id: \.title) { day in
                        Text(day.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(day.chats) { saved in
                            ChatHistoryRow(saved: saved, selected: saved.id == selected) { chat.open(saved) } delete: {
                                withAnimation(.easeOut(duration: 0.18)) { chat.delete(saved) }
                            }
                            .id(saved.id)
                        }
                    }
                }
                .padding(.horizontal, gutter)
                .padding(.bottom, 12)
            }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 6)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                }
            }
            .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    private var nothing: some View {
        VStack(spacing: 6) {
            Image(systemName: query.isEmpty ? "bubble.left.and.text.bubble.right" : "magnifyingglass")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.3))
            Text(query.isEmpty ? "No chats yet" : "No chats match")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            if query.isEmpty {
                Text("Questions answered in Search and chats you have here are kept in this list.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if clearing {
                Text("Delete every saved chat?")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("Cancel") { clearing = false }.buttonStyle(NotchPillButtonStyle(height: 24))
                Button("Delete All") { clearing = false; chat.clearHistory() }
                    .buttonStyle(NotchPillButtonStyle(height: 24))
            } else {
                if !chat.messages.isEmpty { Button("Copy Current Chat", action: copyCurrent).buttonStyle(NotchPillButtonStyle(height: 24)) }
                Spacer(minLength: 0)
                Button("Clear History…") { clearing = true }.buttonStyle(NotchPillButtonStyle(height: 24))
            }
        }
        .padding(.horizontal, gutter)
        .padding(.top, 6)
        .padding(.bottom, gutter)
    }

    private func copyCurrent() {
        let text = chat.messages.map { ($0.role == .user ? "> " : "") + ($0.text.isEmpty ? $0.files.joined(separator: ", ") : $0.text) }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Haptics.tap()
        chat.browsing = false
    }
}

struct ChatHistoryRow: View {
    let saved: ChatStore.Saved
    let selected: Bool
    let open: () -> Void
    let delete: () -> Void
    @State var hovering = false

    /// Its heading says "Yesterday" already.
    private var when: String {
        Calendar.current.isDateInYesterday(saved.updated) ? saved.updated.formatted(date: .omitted, time: .shortened) : saved.updated.inList
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if saved.isGuide {
                        Image(systemName: "cursorarrow.rays")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                            .accessibilityLabel("Guide")
                    }
                    Text(saved.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(when)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize()
                        // The delete button takes its place under the pointer.
                        .opacity(hovering ? 0 : 1)
                }
                Text(saved.preview)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .padding(.trailing, 24)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(selected ? 0.13 : hovering ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if hovering {
                Button(action: delete) { Image(systemName: "trash").font(.system(size: 11, weight: .medium)) }
                    .buttonStyle(NotchIconButtonStyle(size: 24))
                    .foregroundStyle(.white.opacity(0.65))
                    .named("Delete this chat")
                    .padding(.trailing, 6)
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open", action: open)
            Button("Delete", role: .destructive, action: delete)
        }
    }
}

extension Date {
    /// Today's time, a weekday this week, a date before that: as Messages' list has it.
    var inList: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        if let week = calendar.date(byAdding: .day, value: -6, to: Date()), self > week { return formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(self, equalTo: Date(), toGranularity: .year) { return formatted(.dateTime.month(.abbreviated).day()) }
        return formatted(.dateTime.month(.abbreviated).day().year())
    }
}
