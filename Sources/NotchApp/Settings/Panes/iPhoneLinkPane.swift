import SwiftUI

/// iPhone Link: NotchApp for iPhone and this Mac, through the person's own iCloud. Off, the page
/// is how to set it up; on, what the phone may see and do.
struct iPhoneLinkPane: View {
    @EnvironmentObject private var s: AppSettings
    @ObservedObject private var sync = MacSync.shared
    @State private var confirmErase = false
    @State private var erasing = false
    @State private var eraseError: String?

    var body: some View {
        SettingsPage(pane: .iphone) {
            if !sync.isAvailable {
                Section {
                    LabeledContent("iPhone Link") {
                        Text("Not in this copy of NotchApp").foregroundStyle(.secondary)
                    }
                } footer: {
                    FooterText("It needs a copy signed for iCloud: the one from NotchApp's releases page.")
                }
            } else if !s.iPhoneSync {
                setUp
            } else {
                connection
                sharing
                iCloudData
            }
        }
    }

    // MARK: Off: how to set it up

    @ViewBuilder private var setUp: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Your Mac, from your iPhone")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Tasks and the note on both, Wake Mac from anywhere, your Mac's battery and agents at a glance, and questions asked of this Mac from the phone.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    step(1, "Install NotchApp on your iPhone", detail: Self.appLink == nil ? "Ask for a TestFlight invite while it's in testing." : nil)
                    step(2, "Sign in to the same iCloud account on both", detail: "Settings › your name on the iPhone; System Settings › your name here.")
                    step(3, "Turn on iPhone Link", detail: "Then open NotchApp on the iPhone: this Mac appears there within a minute.")
                }
                HStack(spacing: 10) {
                    if let link = Self.appLink {
                        Button("Get NotchApp for iPhone") { NSWorkspace.shared.open(link) }
                    }
                    Spacer()
                    Button("Turn On iPhone Link") { withAnimation(.snappy) { s.iPhoneSync = true } }
                        .buttonStyle(.capsuleProminent)
                        .controlSize(.large)
                }
            }
            .padding(.vertical, 8)
        } footer: {
            FooterText(Self.privacy)
        }
    }

    private func step(_ n: Int, _ title: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .frame(width: 20, height: 20)
                .background(Circle().fill(.quaternary))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: On

    @ViewBuilder private var connection: some View {
        Section {
            LabeledContent("iPhone") {
                Text(phoneText).foregroundStyle(.secondary)
            }
            LabeledContent("Status") {
                HStack(spacing: 8) {
                    Text(statusText).foregroundStyle(.secondary)
                    Button("Sync Now") { Task { await sync.syncNow() } }
                        .disabled(sync.status == .syncing)
                }
            }
        } header: {
            Text("Connection")
        } footer: {
            FooterText(Self.privacy)
        }
    }

    @ViewBuilder private var sharing: some View {
        Section {
            LabeledContent("Tasks and the note") {
                Text("Always, on both").foregroundStyle(.secondary)
            }
            ToggleRow("Show this Mac on iPhone",
                      subtitle: s.agentsEnabled ? "Your coding agents (and when one is waiting for you), the battery and what's playing."
                                                : "The battery and what's playing. Turn on Agents to see your coding agents there too.",
                      isOn: $s.iPhoneShowMac)
            ToggleRow("Clipboard history", subtitle: "Texts and links you copy (the latest 40). Images, files and passwords stay here.",
                      isOn: $s.iPhoneClipboard)
            ToggleRow("Chats", subtitle: "Read the chat window's conversations there, and carry them on.", isOn: $s.iPhoneChats)
            ToggleRow("Meeting notes", subtitle: "Kept calls' notes, action items and transcripts (the latest 20). Recordings stay here.",
                      isOn: $s.iPhoneMeetings)
        } header: {
            Text("On your iPhone")
        }
        Section {
            ToggleRow("Let iPhone ask this Mac",
                      subtitle: "Questions answered by Search, Guide agents\(s.guideAgents ? "" : " (turn on in Guide)"), and a few commands: music, Keep Awake, the timer, Wake Mac. Agent permission prompts stay on the Mac.",
                      isOn: $s.iPhoneRequests)
            if s.iPhoneRequests {
                ToggleRow("Let iPhone use Guide on this Mac",
                          subtitle: "Ask from iPhone for something to be done here, and Guide does it on this screen a step at a time. Each step goes to the phone as a picture of the screen, through your iCloud, and runs only when you OK it there. Passwords and sign-ins stay yours.",
                          isOn: $s.iPhoneGuide)
                if s.recall {
                    ToggleRow("Let iPhone search Recall",
                              subtitle: "It asks; this Mac searches and sends back what it found. Your screen history itself never leaves the Mac.",
                              isOn: $s.iPhoneRecall)
                }
            }
        } header: {
            Text("From your iPhone")
        }
    }

    @ViewBuilder private var iCloudData: some View {
        Section {
            LabeledContent("NotchApp's data in iCloud") {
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
                Text("Tasks, the note, chats, clipboard items and everything else NotchApp keeps in iCloud. iPhone Link turns off here and on your iPhone; each keeps what it has. Turn it on again to start over.")
            }
            .alert("Couldn't delete it", isPresented: Binding(get: { eraseError != nil }, set: { if !$0 { eraseError = nil } })) {
                Button("OK") { eraseError = nil }
            } message: {
                Text(eraseError ?? "")
            }
        }
    }

    // MARK: Words

    /// Where to get the iPhone app, once it has a public link (TestFlight's or the App Store's).
    static let appLink: URL? = nil

    private static let privacy = "Through your own iCloud account, encrypted end to end: Apple keeps a copy it can't read. Nothing goes to any other server."

    private var phoneText: String {
        guard let heard = PhoneRequests.lastHeard else { return "Waiting: open NotchApp on your iPhone" }
        return "Last heard from \(heard.formatted(.relative(presentation: .named)))"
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
