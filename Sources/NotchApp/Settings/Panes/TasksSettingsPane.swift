import SwiftUI

struct TasksSettingsPane: View {
    @EnvironmentObject private var s: AppSettings
    @ObservedObject private var sync = MacSync.shared
    @State var confirmErase = false
    @State var erasing = false
    @State var eraseError: String?

    var body: some View {
        SettingsPage(pane: .tasks) {
            Section {
                if s.tasksEnabled {
                    ToggleRow("Open count beside the notch", isOn: $s.showTaskCount)
                    ToggleRow("Notes scratchpad", subtitle: "A free-form note next to your tasks, saved automatically.", isOn: $s.notesEnabled)
                }
            }
            if s.tasksEnabled {
                iPhoneSection
            }
            Section {
                if RambleStore.canDictate {
                    ToggleRow("Dictate when Ramble opens",
                              subtitle: "Start talking straight away: it's turned into text on this Mac. Any dictation app can type into the box too.",
                              isOn: $s.rambleAutoDictate)
                } else {
                    LabeledContent("Dictation") {
                        Text("Any dictation app works: it types into the Ramble box")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Ramble")
            } footer: {
                FooterText("Type “ramble” in the bar or press \(HotKeys.combo(for: .ramble)?.display ?? "its shortcut"), talk or type everything on your mind, then Turn into Tasks: AI drafts tasks, events and a note, and you review them first.")
            }
            if s.tasksEnabled {
                Section {
                    ToggleRow("Morning brief", subtitle: "Drops down the first time you unlock your Mac each day.", isOn: $s.morningBrief)
                    if s.morningBrief {
                        Picker("Show after", selection: $s.briefHour) {
                            ForEach(Array(4...12), id: \.self) { h in Text(hourLabel(h)).tag(h) }
                        }
                    }
                    ToggleRow("Nudge before tasks are due", subtitle: "Type due dates naturally: “send deck by Friday 3pm”.", isOn: $s.dueNudges)
                    if s.dueNudges {
                        Picker("Nudge", selection: $s.nudgeLeadMinutes) {
                            Text("30 minutes before").tag(30)
                            Text("1 hour before").tag(60)
                            Text("2 hours before").tag(120)
                            Text("4 hours before").tag(240)
                            Text("1 day before").tag(1440)
                        }
                    }
                } header: {
                    Text("Reminders")
                } footer: {
                    HStack {
                        Spacer()
                        Button("Show Brief Now") { BriefingService.shared.maybeShowBrief(force: true) }
                            .disabled(!s.morningBrief)
                    }
                }
            }
        }
    }
}

extension TasksSettingsPane {
    /// Tasks and the note on NotchApp for iPhone.
    @ViewBuilder var iPhoneSection: some View {
        Section {
            if sync.isAvailable {
                ToggleRow("Sync with iPhone", subtitle: "Today's tasks and your note, on NotchApp for iPhone.", isOn: $s.iPhoneSync)
                if s.iPhoneSync {
                    ToggleRow("Show this Mac on iPhone",
                              subtitle: s.agentsEnabled ? "Your coding agents (and when one is waiting for you), the battery and what's playing."
                                                        : "The battery and what's playing. Turn on Agents to see your coding agents there too.",
                              isOn: $s.iPhoneShowMac)
                    ToggleRow("Let iPhone ask this Mac",
                              subtitle: "Questions answered by Search, Guide agents\(s.guideAgents ? "" : " (turn on in Guide)"), and a few commands: music, Keep Awake, the timer. Agent permission prompts stay on the Mac.",
                              isOn: $s.iPhoneRequests)
                    if s.iPhoneRequests {
                        ToggleRow("Let iPhone use Guide on this Mac",
                                  subtitle: "Ask from iPhone for something to be done here, and Guide does it on this screen a step at a time. Each step goes to the phone as a picture of the screen, through your iCloud, and runs only when you OK it there. Passwords and sign-ins stay yours.",
                                  isOn: $s.iPhoneGuide)
                    }
                    ToggleRow("Clipboard history on iPhone", subtitle: "Texts and links you copy (the latest 40). Images, files and passwords stay here.",
                              isOn: $s.iPhoneClipboard)
                    ToggleRow("Chats on iPhone", subtitle: "Read the chat window's conversations there, and carry them on.", isOn: $s.iPhoneChats)
                    ToggleRow("Meeting notes on iPhone", subtitle: "Kept calls' notes, action items and transcripts (the latest 20). Recordings stay here.",
                              isOn: $s.iPhoneMeetings)
                    if s.recall {
                        ToggleRow("Let iPhone search Recall",
                                  subtitle: "It asks; this Mac searches and sends back what it found. Your screen history itself never leaves the Mac.",
                                  isOn: $s.iPhoneRecall)
                    }
                    LabeledContent("Status") {
                        HStack(spacing: 8) {
                            Text(statusText).foregroundStyle(.secondary)
                            Button("Sync Now") { Task { await sync.syncNow() } }
                                .disabled(sync.status == .syncing)
                        }
                    }
                }
                if s.iPhoneSync {
                    LabeledContent("iCloud data") {
                        Button("Delete…", role: .destructive) { confirmErase = true }
                            .disabled(erasing)
                    }
                    .confirmationDialog("Delete NotchApp's data from iCloud?", isPresented: $confirmErase) {
                        Button("Delete from iCloud", role: .destructive) {
                            erasing = true
                            Task {
                                eraseError = await sync.eraseEverywhere()
                                erasing = false
                            }
                        }
                    } message: {
                        Text("Tasks, the note, chats, clipboard items and everything else NotchApp keeps in iCloud. Sync turns off here and on your iPhone; each keeps what it has. Turn Sync with iPhone on again to start over.")
                    }
                    .alert("Couldn't delete it", isPresented: Binding(get: { eraseError != nil }, set: { if !$0 { eraseError = nil } })) {
                        Button("OK") { eraseError = nil }
                    } message: {
                        Text(eraseError ?? "")
                    }
                }
            } else {
                LabeledContent("Sync with iPhone") {
                    Text("Not in this copy of NotchApp").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("iPhone")
        } footer: {
            FooterText("Through your iCloud account, encrypted end to end: Apple keeps a copy it can't read. Nothing goes to any other server.")
        }
    }

    private var statusText: String {
        switch sync.status {
        case .off(let why): why
        case .syncing: "Syncing…"
        case .upToDate(let date?): "Up to date, \(date.formatted(.relative(presentation: .named)))"
        case .upToDate(nil): "Up to date"
        case .failed(let why): "Couldn't sync: \(why)"
        }
    }
}

private func hourLabel(_ h: Int) -> String {
    let date = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!
    return date.formatted(date: .omitted, time: .shortened)
}
