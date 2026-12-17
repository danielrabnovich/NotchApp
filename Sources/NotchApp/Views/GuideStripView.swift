import SwiftUI

/// Guide under the closed notch: what you're saying while you hold the key, then what it's looking
/// at, then the sentence it's saying. Hover for a button to stop it.
struct GuideStripView: View {
    @ObservedObject private var guide = GuideStore.shared
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            icon
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                switch guide.phase {
                case .listening:
                    if guide.heard.isEmpty {
                        Text(guide.area == nil ? "Listening…" : "Listening… ask about what you picked").foregroundStyle(.white.opacity(0.5))
                    } else {
                        Text(guide.heard).foregroundStyle(.white.opacity(0.95))
                            .lineLimit(2).truncationMode(.head) // the newest words are at the end
                    }
                case .thinking(let what):
                    Text(guide.heard).foregroundStyle(.white.opacity(0.45)).lineLimit(1).truncationMode(.head)
                    Text(what + "…").foregroundStyle(.white.opacity(0.8))
                case .answering:
                    // A long sentence shrinks a little before it would lose its end.
                    Text(shown).foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2).truncationMode(.tail).minimumScaleFactor(0.85)
                        .animation(.easeOut(duration: 0.15), value: shown)
                case .waiting(let step):
                    // The step stays up while it's their turn, led by its number.
                    (Text("Step \(step)  ").foregroundStyle(Color.accentColor) + Text(guide.reply).foregroundStyle(.white.opacity(0.95)))
                        .lineLimit(2).truncationMode(.tail).minimumScaleFactor(0.85)
                case .confirming:
                    // The reply stays up while the list under it waits for an OK.
                    Text(guide.reply.isEmpty ? "Check the list below." : guide.reply).foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.85)
                    Text("Nothing changes until you OK it below.").foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                case .failed(let message):
                    Text(message).foregroundStyle(.orange.opacity(0.9)).lineLimit(2).minimumScaleFactor(0.85)
                case .idle:
                    EmptyView()
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            if hovering {
                if guide.canContinueOnPhone {
                    Button { guide.continueOnPhone() } label: {
                        Image(systemName: "iphone.gen3").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help("Continue on iPhone: Guide does the rest, and you OK each step there")
                    .transition(.opacity)
                }
                Button { GuideTypeBox.shared.open() } label: {
                    Image(systemName: "keyboard").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help(isWaiting ? "Ask about this step in writing" : "Type a question")
                .transition(.opacity)
                Button { guide.cancel() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Stop Guide")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onHover { h in
            withAnimation(.easeOut(duration: 0.12)) { hovering = h }
            guide.hold(h)
        }
        .contextMenu {
            if !guide.reply.isEmpty {
                MenuItem("Copy Reply", "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(guide.reply, forType: .string)
                }
            }
            if guide.canContinueOnPhone {
                MenuItem("Continue on iPhone", "iphone.gen3") { guide.continueOnPhone() }
            }
            MenuItem("Type a Question", "keyboard") { GuideTypeBox.shared.open() }
            MenuItem("Stop Guide", "xmark") { guide.cancel() }
        }
    }

    private var isWaiting: Bool {
        if case .waiting = guide.phase { true } else { false }
    }

    /// The sentence being said, else (before the voice starts, or with no voice, once it's done) the whole reply.
    private var shown: String {
        guide.saying.isEmpty ? guide.reply : guide.saying
    }

    @ViewBuilder private var icon: some View {
        switch guide.phase {
        case .listening:
            LevelBars(level: CGFloat(guide.level))
        case .thinking:
            Image(systemName: "cursorarrow.rays")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .symbolEffect(.pulse, options: .repeating)
        case .confirming:
            Image(systemName: "folder")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        case .waiting:
            Image(systemName: "hand.tap")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, options: .repeating)
        case .answering, .idle:
            Image(systemName: "cursorarrow.rays")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
        }
    }
}

/// The mic's level as four bars, the middle ones reaching furthest, so it reads as a voice.
private struct LevelBars: View {
    let level: CGFloat
    private let reach: [CGFloat] = [0.55, 1, 0.8, 0.45]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(reach.indices, id: \.self) { i in
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 2.5, height: 3 + 11 * level * reach[i])
            }
        }
        .frame(height: 14)
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityLabel("Listening")
    }
}
