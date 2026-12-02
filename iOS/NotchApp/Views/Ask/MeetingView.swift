import NotchSync
import SwiftUI

/// A call the Mac kept: its notes, action items, who was there, and the transcript. Read-only.
struct MeetingView: View {
    let meeting: SyncMeeting
    @State private var showTranscript = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NP.sectionGap) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(meeting.title.isEmpty ? "Meeting" : meeting.title)
                        .font(.title2.weight(.bold))
                        .textSelection(.enabled)
                    Text(MeetingRow.detail(meeting)).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)

                if let actions = meeting.actions, !actions.isEmpty {
                    TitledSection(header: Header("Action Items", detail: "\(actions.count)")) {
                        Panel {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(actions.enumerated()), id: \.offset) { _, item in
                                    Label {
                                        Text(item).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    } icon: {
                                        Image(systemName: "circle").foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                TitledSection(header: Header("Notes")) {
                    Panel {
                        if let notes = meeting.notes, !notes.isEmpty {
                            MarkdownText(notes).textSelection(.enabled)
                        } else {
                            Text("No notes yet. Ask for them in the meeting's card on your Mac.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let attendees = meeting.attendees, !attendees.isEmpty {
                    TitledSection(header: Header("Who Was There")) {
                        Panel { Text(attendees.joined(separator: ", ")).textSelection(.enabled) }
                    }
                }

                if !meeting.transcript.isEmpty {
                    TitledSection(header: Header("Transcript", detail: showTranscript ? "Hide" : "Show") {
                        withAnimation(.snappy) { showTranscript.toggle() }
                    }) {
                        if showTranscript {
                            Panel {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(meeting.transcript)
                                        .font(.subheadline)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if meeting.truncated {
                                        Text("The rest is on your Mac.").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, NP.side)
            .padding(.bottom, 32)
        }
        .background(NP.background)
        .navigationTitle("Meeting")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: Self.shareText(meeting)) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }

    static func shareText(_ meeting: SyncMeeting) -> String {
        var text = "\(meeting.title)\n\(MeetingRow.detail(meeting))\n"
        if let actions = meeting.actions, !actions.isEmpty {
            text += "\nAction items:\n" + actions.map { "• \($0)" }.joined(separator: "\n") + "\n"
        }
        if let notes = meeting.notes { text += "\n" + notes + "\n" }
        return text
    }
}

/// A kept call in a list: its title, when, and how long.
struct MeetingRow: View {
    let meeting: SyncMeeting

    var body: some View {
        TileRow(symbol: "person.2.wave.2.fill", color: NP.calm,
                title: meeting.title.isEmpty ? "Meeting" : meeting.title,
                subtitle: meeting.notes.map(plain) ?? Self.detail(meeting)) {
            Text(meeting.started, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    /// "Tue, Dec 1, 3:00 PM · 42 min · Zoom"
    static func detail(_ meeting: SyncMeeting) -> String {
        let minutes = max(1, Int(meeting.ended.timeIntervalSince(meeting.started) / 60))
        var parts = [meeting.started.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()), "\(minutes) min"]
        if !meeting.app.isEmpty { parts.append(meeting.app) }
        return parts.joined(separator: " · ")
    }
}
