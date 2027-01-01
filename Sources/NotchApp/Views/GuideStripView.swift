import SwiftUI
import NotchSync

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
                    Text(guide.heard).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.head)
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
                    Text("Nothing changes until you OK it below.").foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                case .offering:
                    // What would start, in full, whatever the reply said about it.
                    Text(offerLead).foregroundStyle(Color.accentColor).lineLimit(1)
                    Text(guide.offer?.job ?? "").foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2).truncationMode(.middle).font(.system(size: 11.5)).minimumScaleFactor(0.85)
                        .help(guide.offer?.job ?? "")
                case .doing:
                    if let step = guide.runStepShown, step.waiting, let effect = step.effect {
                        (Text("Confirm  ").foregroundStyle(Color.orange) + Text(Self.plain(step.say)).foregroundStyle(.white.opacity(0.95)))
                            .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.85)
                        Text(effect).foregroundStyle(.white.opacity(0.65))
                            .lineLimit(2).truncationMode(.middle).font(.system(size: 11)).minimumScaleFactor(0.85)
                            .help(effect)
                    } else if let step = guide.runStepShown {
                        (Text(step.waiting ? (step.risky ? "Confirm  " : "Your turn  ") : "Step \(step.number)  ")
                            .foregroundStyle(step.risky && step.waiting ? Color.orange : Color.accentColor)
                         + Text(Self.plain(step.say)).foregroundStyle(.white.opacity(0.95)))
                            .lineLimit(2).truncationMode(.tail).minimumScaleFactor(0.85)
                            .animation(.easeOut(duration: 0.15), value: step.say)
                    } else {
                        Text("Working on it…").foregroundStyle(.white.opacity(0.8))
                    }
                case .failed(let message):
                    Text(message).foregroundStyle(.orange.opacity(0.9)).lineLimit(2).minimumScaleFactor(0.85)
                case .idle:
                    EmptyView()
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            if guide.phase == .doing, let step = guide.runStepShown, step.waiting {
                answerButtons(step)
            }
            if guide.phase == .offering {
                HStack(spacing: 6) {
                    StripButton(title: "Not Now", prominent: false) { guide.declineOffer() }
                    StripButton(title: "Start", prominent: true) { guide.acceptOffer() }
                }
                .fixedSize()
            }
            if hovering {
                if guide.canContinueOnPhone {
                    Button { guide.continueOnPhone() } label: {
                        Image(systemName: "iphone.gen3").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .named("Continue on iPhone: Guide does the rest, and you OK each step there")
                    .transition(.opacity)
                }
                Button { GuideTypeBox.shared.open() } label: {
                    Image(systemName: "keyboard").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .named(isWaiting ? "Ask about this step in writing" : "Type a question")
                .transition(.opacity)
                Button { guide.cancel() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .named("Stop Guide")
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

    /// For a step waiting on them (they can also just say it): Yes or Skip for a risky one,
    /// I've Done It for a hand-off; a question is answered by voice or the keyboard button.
    @ViewBuilder private func answerButtons(_ step: GuideStore.RunStep) -> some View {
        HStack(spacing: 6) {
            switch step.kind {
            case .handoff:
                StripButton(title: "I've Done It", prominent: true) { GuideRemote.shared.answerOnMac(.didIt) }
            case .ask:
                StripButton(title: "Answer", prominent: true) { GuideTypeBox.shared.open() }
            default:
                StripButton(title: "Skip", prominent: false) { GuideRemote.shared.answerOnMac(.skip) }
                StripButton(title: "Yes", prominent: true) { GuideRemote.shared.answerOnMac(.approve) }
            }
        }
    }

    private var offerLead: String {
        if case .agent = guide.offer?.kind { "Start an agent on this?" } else { "Do this for you?" }
    }

    /// "Confirm: send it" reads as "Send it" after the orange Confirm.
    static func plain(_ say: String) -> String {
        // The model may lead in with what it sees ("Onion is ticked. Confirm: submit it."): the question is what's shown.
        guard let at = GuideRisk.confirmMark(in: say) else { return say }
        var rest = say[at.upperBound...]
        if let first = rest.first { rest = Substring(first.uppercased()) + rest.dropFirst() }
        return String(rest)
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
        case .waiting, .offering:
            Image(systemName: "hand.tap")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, options: .repeating)
        case .doing:
            Image(systemName: guide.runStepShown?.waiting == true ? "hand.raised" : "cursorarrow.click.2")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(guide.runStepShown.map { $0.waiting && $0.risky } == true ? Color.orange : Color.accentColor)
                .symbolEffect(.pulse, options: .repeating, isActive: guide.runStepShown?.waiting != true)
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

/// A small capsule button on the strip.
private struct StripButton: View {
    let title: String
    let prominent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(prominent ? .black : .white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(prominent ? Color.white.opacity(0.92) : Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }
}
