import NotchSync
import SwiftUI

/// Ramble, as on the Mac: say (or type) everything on your mind, then turn it into tasks you
/// look over before they're added. With a `seed` (the note), it starts from that text instead of
/// listening, and leaves the note as it is.
struct RambleSheet: View {
    @Environment(TaskList.self) private var tasks
    @Environment(NoteStore.self) private var note
    @Environment(\.dismiss) private var dismiss
    var seed: String?
    @State private var dictation = Dictation()
    @State private var drafts: [Draft] = []
    @State private var leftover = ""
    @State private var thinking = false
    @State private var drafted = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if drafted { review } else { capture }
                }
                .padding(NP.side)
            }
            .background(NP.background)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(drafted ? "Look it over" : seed == nil ? "Ramble" : "Tasks from Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dictation.stop(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if drafted {
                        Button(addTitle, systemImage: "checkmark") { add() }
                            .disabled(!drafts.contains(where: \.keep) && (seed != nil || leftover.isEmpty))
                    } else {
                        Button("Make Tasks", systemImage: "wand.and.sparkles") { Task { await draft() } }
                            .disabled(dictation.text.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
                    }
                }
            }
            .animation(.snappy, value: drafted)
            .animation(.snappy, value: dictation.listening)
        }
        .task {
            if let seed {
                dictation.edit(seed)
                await draft()
            } else {
                await dictation.start()
            }
        }
        .onDisappear { dictation.stop() }
    }

    private var addTitle: String {
        let count = drafts.filter(\.keep).count
        return count == 0 ? "Add" : "Add \(count)"
    }

    // MARK: Capture

    private var capture: some View {
        VStack(alignment: .leading, spacing: 22) {
            TextField("Say or type everything on your mind: errands, calls, the thing due Friday…",
                      text: Binding(get: { dictation.text }, set: { dictation.edit($0) }), axis: .vertical)
                .font(.title3)
                .lineLimit(6...)
                .padding(NP.padding)
                .background(NP.panel, in: .rect(cornerRadius: NP.radius, style: .continuous))
            if let problem = dictation.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(NP.now)
            }
            VStack(spacing: 14) {
                MicButton(listening: dictation.listening, thinking: thinking) {
                    if dictation.listening { dictation.stop() } else { Task { await dictation.start() } }
                }
                Text(thinking ? "Sorting it into tasks…" : dictation.listening ? "Listening. Tap to pause." : "Tap to talk")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            Text(RambleDrafter.modelAvailable
                 ? "Heard and sorted on this iPhone, with Apple Intelligence. Nothing you say leaves it."
                 : "Heard on this iPhone. Each sentence becomes a task; nothing you say leaves the phone.")
                .font(.caption).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Review

    private var review: some View {
        VStack(alignment: .leading, spacing: NP.sectionGap) {
            if drafts.isEmpty {
                Panel {
                    Text(seed == nil ? "No tasks in that one. It can still go to your note." : "No tasks in the note.")
                        .foregroundStyle(.secondary)
                }
            } else {
                TitledSection(header: Header("Tasks", detail: "\(drafts.filter(\.keep).count) of \(drafts.count)")) {
                    RowGroup(data: drafts, inset: 52) { draft in
                        DraftRow(draft: binding(for: draft))
                    }
                }
            }
            if seed == nil && !leftover.isEmpty {
                TitledSection(header: Header("For your note")) {
                    TextField("", text: $leftover, axis: .vertical)
                        .font(.callout.monospaced())
                        .padding(NP.padding)
                        .background(NP.panel, in: .rect(cornerRadius: NP.radius, style: .continuous))
                }
            }
            if seed == nil {
                Button("Back to what I said", systemImage: "arrow.uturn.backward") {
                    Haptics.tap()
                    drafted = false
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func binding(for draft: Draft) -> Binding<Draft> {
        Binding(get: { drafts.first { $0.id == draft.id } ?? draft },
                set: { new in if let i = drafts.firstIndex(where: { $0.id == draft.id }) { drafts[i] = new } })
    }

    private func draft() async {
        dictation.stop()
        thinking = true
        let result = await RambleDrafter.drafts(from: dictation.text)
        thinking = false
        drafts = result.tasks
        leftover = result.note.trimmingCharacters(in: .whitespacesAndNewlines)
        Haptics.success()
        drafted = true
    }

    private func add() {
        for draft in drafts where draft.keep {
            tasks.add(title: draft.title, due: draft.due)
        }
        if seed == nil, !leftover.isEmpty {
            let current = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            note.text = current.isEmpty ? leftover : current + "\n" + leftover
        }
        Haptics.success()
        dismiss()
    }
}

private struct DraftRow: View {
    @Binding var draft: Draft

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button {
                Haptics.select()
                draft.keep.toggle()
            } label: {
                Image(systemName: draft.keep ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(draft.keep ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 3) {
                TextField("Task", text: $draft.title, axis: .vertical).font(.body.weight(.medium))
                if let due = draft.due {
                    Label(DuePreset.describe(due), systemImage: "clock")
                        .font(.caption.weight(.semibold)).foregroundStyle(NP.now)
                }
            }
            .opacity(draft.keep ? 1 : 0.4)
        }
        .padding(.horizontal, NP.padding)
        .padding(.vertical, 13)
    }
}

/// The big round button: breathing rings while it listens.
private struct MicButton: View {
    let listening: Bool
    let thinking: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.send()
            action()
        } label: {
            ZStack {
                if listening {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        ZStack {
                            ForEach(0..<2, id: \.self) { i in
                                let phase = (t / 1.6 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                                Circle()
                                    .stroke(Color.accentColor.opacity(0.5 * (1 - phase)), lineWidth: 2)
                                    .scaleEffect(1 + phase * 0.6)
                            }
                        }
                    }
                }
                Circle()
                    .fill(listening ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(NP.panel))
                Group {
                    if thinking {
                        ProgressView().controlSize(.large)
                    } else {
                        Image(systemName: listening ? "waveform" : "mic.fill")
                            .font(.system(size: 34, weight: .semibold))
                            .symbolEffect(.variableColor.iterative, isActive: listening)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .foregroundStyle(listening ? .white : Color.accentColor)
            }
            .frame(width: 96, height: 96)
        }
        .buttonStyle(.pressable(0.92))
        .disabled(thinking)
        .accessibilityLabel(listening ? "Pause listening" : "Start listening")
    }
}
