import SwiftUI

/// Every field you write something to send in, as Messages draws it: the text grows inside a
/// rounded field, the send button sits inside it at the bottom right, and Return starts a new
/// line. Empty, the button's place can hold the field's other action (Ramble's waveform, putting
/// the keyboard away), as Messages puts the microphone there.
struct MessageField: View {
    enum Surface {
        /// A card on the page.
        case panel
        /// Floating over content, on Liquid Glass.
        case glass
        /// Inside a card.
        case fill
    }

    /// What the button does while there's nothing to send.
    struct Idle {
        var symbol: String
        var label: String
        var action: () -> Void
    }

    let placeholder: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var surface: Surface = .panel
    var sendSymbol = "arrow.up"
    var idle: Idle?
    let send: () -> Void

    static let height: CGFloat = 48
    private let button: CGFloat = 34

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...6)
                .focused(focus)
                // As tall as the button, so one line sits level with it; longer text grows down
                // from there and the button stays at the bottom.
                .frame(minHeight: button)
            trailing
        }
        .padding(.leading, 16).padding(.trailing, 7).padding(.vertical, 7)
        .background { background }
        .animation(.snappy, value: canSend)
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @ViewBuilder private var trailing: some View {
        if !canSend, let idle {
            Button {
                Haptics.tap()
                idle.action()
            } label: {
                Image(systemName: idle.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(width: button, height: button)
                    .contentShape(.circle)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(idle.label)
            .transition(.scale.combined(with: .opacity))
        } else {
            Button {
                guard canSend else { return }
                send()
            } label: {
                Image(systemName: sendSymbol)
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: button, height: button)
                    .background(canSend ? Color.accentColor : Color.secondary.opacity(0.35), in: .circle)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.pressable(0.88))
            .disabled(!canSend)
            .accessibilityLabel("Send")
            .transition(.scale.combined(with: .opacity))
        }
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: Self.height / 2, style: .continuous)
        switch surface {
        case .panel: shape.fill(NP.panel)
        case .glass: Color.clear.glassEffect(.regular.interactive(), in: shape)
        case .fill: shape.fill(Color(uiColor: .tertiarySystemFill))
        }
    }
}
