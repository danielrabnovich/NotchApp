import NotchSync
import SwiftUI

struct SettingsSheet: View {
    @Environment(SyncCenter.self) private var sync
    @Environment(MacStore.self) private var macs
    @Environment(\.dismiss) private var dismiss
    @State private var syncing = false

    var body: some View {
        @Bindable var macs = macs
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        // The app's own icon, so the sheet says whose settings these are.
                        Image("AppMark")
                            .resizable()
                            .frame(width: 56, height: 56)
                            .clipShape(.rect(cornerRadius: 13, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NotchApp Pocket").font(.headline)
                            Text(macs.mac.map { "With \($0.name)" } ?? "Not connected to a Mac yet")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(Color.clear)

                Section {
                    HStack(spacing: 10) {
                        Circle().fill(statusColor).frame(width: 9, height: 9)
                            .shadow(color: statusColor.opacity(0.7), radius: 3)
                        Text("iCloud")
                        Spacer()
                        Text(statusText).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                            .contentTransition(.opacity)
                    }
                    Button {
                        Haptics.tap()
                        Task {
                            syncing = true
                            await sync.syncNow()
                            syncing = false
                            if case .failed = sync.status { Haptics.warning() } else { Haptics.success() }
                        }
                    } label: {
                        HStack {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                                .symbolEffect(.rotate, isActive: syncing)
                            Spacer()
                        }
                    }
                    .disabled(syncing)
                } header: {
                    Text("Sync")
                } footer: {
                    Text("Tasks, the note, your Mac's status and what you ask it go through your own iCloud, encrypted end to end: Apple keeps a copy it can't read. Nothing goes to any other server.")
                }
                Section {
                    Toggle(isOn: $macs.notifyWhenWaiting) {
                        Label("Tell me when an agent needs me", systemImage: "bell.badge")
                    }
                    Toggle(isOn: $macs.liveActivity) {
                        Label("Agents in the Dynamic Island", systemImage: "capsule.inset.filled")
                    }
                } header: {
                    Text("Agents")
                } footer: {
                    Text("Permission prompts are answered on your Mac only: the phone shows them, it never approves them.")
                }
                if let mac = macs.mac {
                    Section {
                        NavigationLink {
                            WakeHelp(mac: mac).toolbar(.hidden, for: .automatic)
                        } label: {
                            Label("Waking \(mac.name)", systemImage: "sun.max")
                        }
                    } header: {
                        Text("Your Mac")
                    } footer: {
                        Text("Wake it from sleep with Wake Mac on the Mac tab, or say “Wake my computer with NotchApp”.")
                    }
                }
                Section {
                    LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                }
            }
            .sensoryFeedback(.selection, trigger: macs.notifyWhenWaiting)
            .sensoryFeedback(.selection, trigger: macs.liveActivity)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    private var statusColor: Color {
        switch sync.status {
        case .off: .secondary
        case .syncing: NP.now
        case .upToDate: NP.calm
        case .failed: NP.today
        }
    }

    private var statusText: String {
        switch sync.status {
        case .off(let why): why
        case .syncing: "Syncing…"
        case .upToDate(let date?): "Synced \(date.formatted(.relative(presentation: .named)))"
        case .upToDate(nil): "Up to date"
        case .failed(let why): "Couldn't sync: \(why)"
        }
    }
}
