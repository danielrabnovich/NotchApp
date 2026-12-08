import SwiftUI

struct StatsPane: View {
    @EnvironmentObject private var s: AppSettings
    @ObservedObject private var live = LiveActivities.shared

    var body: some View {
        SettingsPage(pane: .stats) {
            Section {
                StatsPreview()
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                let off = StatKind.arranged(s).filter { s.statsHidden.contains($0.rawValue) }
                if !off.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(off) { kind in chip(kind) }
                    }
                    .padding(.vertical, 4)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: off)
                }
            } header: {
                Text("Cards")
            } footer: {
                HStack(alignment: .top) {
                    FooterText("Drag a card to move it; point at one and click − to take it off. With five or six, the names shorten to three letters. Right-click the Stats page in the notch to show or hide cards there too.")
                    Spacer()
                    if !s.statsOrder.isEmpty || !s.statsHidden.isEmpty {
                        Button("Reset") {
                            withAnimation(.snappy) { s.statsOrder = []; s.statsHidden = [] }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }
            Section {
                ChoiceRow("Temperature", selection: $s.useFahrenheit, options: [false, true], title: { $0 ? "Fahrenheit" : "Celsius" })
            }
            Section {
                ForEach([LiveItem.cpu, .memory, .gpu, .temperature, .power], id: \.self) { item in
                    Toggle(isOn: Binding(get: { live.slot(for: item) != nil },
                                         set: { $0 ? live.pin(item) : live.unpin(item) })) {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(item.tint.gradient))
                            RowLabel(title: item.title, subtitle: item.detail, shown: true)
                        }
                    }
                    .disabled(live.slot(for: item) == nil && live.isFull(.left) && live.isFull(.right))
                }
            } header: {
                Text("Beside the notch")
            } footer: {
                HStack(spacing: 4) {
                    FooterText("Readings stay in view while the notch is closed; click one for its card.")
                    Button("Arrange Glances…") { SettingsRouter.shared.pane = .live }
                        .buttonStyle(.link)
                        .font(.caption)
                        .fixedSize()
                }
            }
        }
    }

    private static func detail(_ kind: StatKind) -> String {
        switch kind {
        case .cpu: "Load per core, temperature, busiest apps"
        case .gpu: "Load, power and graphics memory"
        case .memory: "Use, pressure, swap and the biggest apps"
        case .power: "Watts by part and by app, battery and fans"
        case .disk: "Reads and writes, free space, busiest apps"
        case .network: "Traffic, connection, signal and ping"
        }
    }

    /// A card that's off, with what it shows: click to put it back, at the end.
    private func chip(_ kind: StatKind) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                var order = StatKind.arranged(s).filter { $0 != kind }.map(\.rawValue)
                order.append(kind.rawValue)
                s.statsOrder = order
                StatKind.setShown(kind, true, in: s)
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: kind.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(kind.tint.gradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(Self.detail(kind)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Put \(kind.title) back on the Stats page")
        .accessibilityLabel("Add \(kind.title)")
    }
}

/// The Stats page as it is in the notch, live, scaled to fit, and edited right there.
private struct StatsPreview: View {
    private let inset: CGFloat = 18
    /// The open notch's page on this Mac (680 points wide on most), less its insets.
    private var size: CGSize {
        CGSize(width: (NotchPresenter.shared.primary?.maxOpenSize.width ?? 680) - 2 * inset, height: 144)
    }

    var body: some View {
        let size = size
        GeometryReader { geo in
            let scale = min(1, geo.size.width / (size.width + 2 * inset))
            StatsView(editing: true)
                .frame(width: size.width, height: size.height)
                .foregroundStyle(.white)
                .padding(inset)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black))
                .environment(\.colorScheme, .dark)
                .notchEnvironment()
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geo.size.width, alignment: .leading)
        }
        .aspectRatio((size.width + 2 * inset) / (size.height + 2 * inset), contentMode: .fit)
    }
}
