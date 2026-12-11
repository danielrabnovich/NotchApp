import SwiftUI

struct GeneralPane: View {
    @EnvironmentObject private var s: AppSettings
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        SettingsPage(pane: .general) {
            Section {
                OpeningPreview()
                    .padding(.vertical, 2)
                OpenModeTiles(selection: $s.openMode)
                if s.openMode == .hover {
                    LabeledContent {
                        HStack {
                            CapsuleSlider(value: $s.hoverDelay, range: 0...1, step: 0.05)
                            Text(String(format: "%.2f s", s.hoverDelay))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .trailing)
                        }
                    } label: {
                        RowLabel(title: "Wait before opening", subtitle: "Longer means fewer accidental opens.")
                    }
                }
                Picker(selection: $s.openTo) {
                    ForEach(NotchTab.allCases) { Text($0.title).tag($0.rawValue) }
                    Divider()
                    Text("Where I left it").tag("last")
                } label: {
                    RowLabel(title: "Opens on", subtitle: "Shortcuts and drops still go where they point.")
                }
                ToggleRow("Ready to type when it opens", subtitle: "The cursor is already in the search bar when the notch opens on hover.",
                          isOn: $s.focusSearchOnHover)
            } header: {
                Text("Opening")
            }
            Section("Displays") {
                Picker("Show the notch on", selection: $s.displayMode) {
                    ForEach(AppSettings.DisplayMode.allCases) { Text($0.label).tag($0) }
                }
                ToggleRow("Fake notch on other displays", subtitle: "Draw a notch on screens that don't have one.", isOn: $s.showFakeNotch)
            }
            Section("System") {
                ToggleRow("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, v in
                        LaunchAtLogin.isEnabled = v
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                ToggleRow("Menu bar icon",
                          subtitle: s.showMenuBarIcon ? nil : "To get back here, right-click the notch or open NotchApp again from Finder.", shown: true,
                          isOn: $s.showMenuBarIcon)
            }
        }
    }
}
