import LocalAuthentication
import NotchSync
import SwiftUI

/// A Guide run on the Mac, as the phone follows it: the screen with what it's about to press
/// outlined, what it'll do in a sentence, and the buttons to OK it, skip it, take over or stop.
struct GuideRunView: View {
    @Environment(AskStore.self) private var asks
    let request: SyncRequest
    let reply: SyncReply?
    /// The step just answered here, until the Mac moves on (or from a notification: `asks`).
    @State private var answeredHere: Int?
    private var answered: Int { max(answeredHere ?? 0, asks.answeredStep(request.id) ?? 0) }
    @State private var answerText = ""
    @State private var zoomed = false
    /// Picking the spot Guide should act on instead, on the full-size picture.
    @State private var pointing = false
    @State private var correcting = false
    @State private var correction = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Guide on your Mac", systemImage: "cursorarrow.click.2")
                    .font(.caption.weight(.semibold)).foregroundStyle(NP.soft)
                Spacer()
                if let step = reply?.guide, step.number > 0, !step.isFinal {
                    Text("Step \(step.number)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(NP.soft)
                    Button("Stop", role: .destructive) { answer(step, .stop) }
                        .foregroundStyle(Color.red.ink)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                        .padding(.leading, 4)
                }
            }
            if let step = reply?.guide {
                content(step)
            } else if let reply, reply.state == .failed {
                Text(reply.text).foregroundStyle(NP.soft)
            } else {
                Label("Waiting for your Mac…", systemImage: "ellipsis")
                    .symbolEffect(.variableColor.iterative)
                    .font(.subheadline).foregroundStyle(NP.soft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("Say something else", isPresented: $correcting) {
            TextField("“Use the other account”", text: $correction)
            Button("Send") {
                let text = correction.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, let step = reply?.guide { answer(step, .reply, text: text) }
                correction = ""
            }
            Button("Cancel", role: .cancel) { correction = "" }
        } message: {
            Text("Guide skips this step and works out the next one with what you say.")
        }
        // "Review and Do It…" on a risky step's notification: Face ID here, then it's sent.
        .task(id: Router.shared.approve?.step) {
            guard let pending = Router.shared.approve, pending.run == request.id,
                  let step = reply?.guide, step.number == pending.step, step.awaiting, answered < step.number else { return }
            Router.shared.approve = nil
            try? await Task.sleep(for: .milliseconds(600)) // Let the thread finish opening first.
            await approve(step, .approve)
        }
        .fullScreenCover(isPresented: $zoomed) {
            if let data = reply?.guide?.image, let image = UIImage(data: data) { ScreenViewer(image: image) }
        }
        #if DEBUG
        .onAppear { if Demo.open == "guide-point" { pointing = true } }
        #endif
        .fullScreenCover(isPresented: $pointing) {
            if let step = reply?.guide, let data = step.image, let image = UIImage(data: data) {
                ScreenViewer(image: image, pick: .init(verb: step.kind == .type ? "Type Here" : "Click Here") { spot in
                    Task { await approve(step, .here, point: spot) }
                })
            }
        }
    }

    @ViewBuilder private func content(_ step: GuideStep) -> some View {
        if let data = step.image, let image = UIImage(data: data) {
            Button {
                Haptics.tap()
                zoomed = true
            } label: {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(NP.hairline, lineWidth: 1)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold)).foregroundStyle(.white)
                            .padding(7).background(.black.opacity(0.45), in: .circle).padding(8)
                    }
            }
            .buttonStyle(.pressable(0.98))
            .accessibilityLabel("Your Mac's screen\(step.app.map { ", \($0) in front" } ?? ""). Tap to enlarge.")
        }

        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: Self.symbol(step.kind))
                .foregroundStyle(tint(step))
                .frame(width: 20)
            Text(step.say)
                .textSelection(.enabled)
                .font(step.isFinal ? .callout : .callout.weight(.semibold))
                .foregroundStyle(step.kind == .failed ? NP.soft : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let files = step.files, !files.isEmpty, !step.isFinal {
            FileList(files: files, destination: step.target)
        }
        if let typing = step.typing, !step.isFinal {
            Label("Types “\(typing)”", systemImage: "keyboard")
                .font(.subheadline).foregroundStyle(NP.soft)
        }
        if step.risky, step.awaiting {
            Label("This may not be undoable. Check the picture before you OK it.", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.red.ink)
        }

        controls(step)

        if !step.log.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(step.log.enumerated()), id: \.offset) { i, line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(NP.soft).frame(width: 18, alignment: .trailing)
                            Text(line).font(.subheadline).foregroundStyle(NP.soft).textSelection(.enabled)
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Steps so far · \(step.log.count)").font(.subheadline.weight(.medium)).foregroundStyle(NP.soft)
            }
            .tint(.secondary)
        }
    }

    @ViewBuilder private func controls(_ step: GuideStep) -> some View {
        if step.isFinal {
            EmptyView()
        } else if step.awaiting, answered < step.number {
            switch step.kind {
            case .ask:
                MessageField(placeholder: "Your answer", text: $answerText, focus: $typing, surface: .fill) { sendAnswer(step) }
            case .handoff:
                Button { answer(step, .didIt) } label: {
                    Text("I've Done It").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            default:
                HStack(spacing: 10) {
                    Button {
                        Task { await approve(step, .approve) }
                    } label: {
                        Text("Do It").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .tint(step.risky ? Color.red.underWords : Color.accentColor)
                    Button { answer(step, .skip) } label: {
                        Text("Skip").font(.body.weight(.medium)).frame(minHeight: 34).padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    Menu {
                        if !step.risky && step.kind != .type {
                            Button("Do This and Safe Steps After", systemImage: "forward.fill") {
                                Task { await approve(step, .approveSafe) }
                            }
                        }
                        if step.image != nil, step.kind == .click || step.kind == .type {
                            Button("Point Somewhere Else…", systemImage: "hand.tap") { pointing = true }
                        }
                        Button("I Did It Myself", systemImage: "hand.point.up.left") { answer(step, .didIt) }
                        Button("Say Something Else…", systemImage: "text.bubble") { correcting = true }
                        Divider()
                        Button("Stop", systemImage: "stop.fill", role: .destructive) { answer(step, .stop) }
                    } label: {
                        Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 34, height: 34)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.circle)
                    .accessibilityLabel("More")
                }
            }
        } else {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(answered >= step.number && step.awaiting ? "Sending to your Mac…"
                     : step.automatic ? "Doing the safe steps without asking" : "Working on your Mac…")
                    .font(.subheadline).foregroundStyle(NP.soft)
                Spacer()
            }
        }
    }

    private func sendAnswer(_ step: GuideStep) {
        let text = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        typing = false
        answer(step, .reply, text: text)
        answerText = ""
    }

    /// A risky step, or letting it go on without asking, needs Face ID (or the passcode) first.
    private func approve(_ step: GuideStep, _ decision: GuideAnswer.Decision, point: CGPoint? = nil) async {
        if step.risky || decision == .approveSafe {
            let reason = step.risky ? "OK a step that may not be undoable" : "Let Guide take safe steps without asking"
            guard await Self.confirmOwner(reason) else { return }
        }
        answer(step, decision, point: point)
    }

    private func answer(_ step: GuideStep, _ decision: GuideAnswer.Decision, text: String? = nil, point: CGPoint? = nil) {
        if decision == .stop { Haptics.remove() } else { Haptics.send() }
        answeredHere = step.number
        asks.answerGuide(request, step: step.number, decision, text: text, point: point)
    }

    /// Face ID (Touch ID, or the passcode when those aren't set up). Once confirmed, the next
    /// three minutes of a run don't ask again.
    static func confirmOwner(_ reason: String) async -> Bool {
        #if DEBUG
        if Demo.isOn { return true }
        #endif
        if Date().timeIntervalSince(confirmedAt) < 180 { return true }
        let context = LAContext()
        var error: NSError?
        // A phone with no passcode can't ask; it isn't locked against anyone either.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        if ok { confirmedAt = Date() }
        return ok
    }
    @MainActor private static var confirmedAt = Date.distantPast

    private func tint(_ step: GuideStep) -> Color {
        switch step.kind {
        case .done: NP.calm.ink
        case .failed: NP.now.ink
        case .stopped: .secondary
        case .handoff, .ask: Color.orange.ink
        default: step.risky ? Color.red.ink : Color.accentColor
        }
    }

    static func symbol(_ kind: GuideStep.Kind) -> String {
        switch kind {
        case .click: "cursorarrow.click"
        case .type: "keyboard"
        case .key: "command"
        case .scroll: "arrow.up.and.down"
        case .open: "safari"
        case .wait: "hourglass"
        case .ask: "questionmark.bubble.fill"
        case .handoff: "hand.raised.fill"
        case .done: "checkmark.circle.fill"
        case .stopped: "stop.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .files: "folder"
        }
    }
}

/// A file step's files, and where they're going.
private struct FileList: View {
    let files: [String]
    let destination: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(files.prefix(8), id: \.self) { name in
                Label(name, systemImage: name.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "doc")
                    .font(.subheadline).lineLimit(1).truncationMode(.middle)
            }
            if files.count > 8 {
                Text("and \(files.count - 8) more").font(.subheadline).foregroundStyle(NP.soft)
            }
            if let destination {
                Label(destination, systemImage: "arrow.turn.down.right")
                    .font(.subheadline.weight(.medium)).foregroundStyle(NP.soft).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// The Mac's screen, full size, to pinch and pan. With `pick`, a tap marks a spot on it and a
/// button sends that spot (as fractions of the picture's size) for Guide to act on instead.
///
/// The zooming is UIKit's own (`ZoomingImage`), as in Photos: pinch around your fingers, pan
/// while zoomed, double-tap to zoom in or out. A SwiftUI pinch laid over a ScrollView lost every
/// two-finger touch to the scroll view, so "Pinch to zoom in" didn't.
private struct ScreenViewer: View {
    struct Pick {
        var verb: String
        var done: (CGPoint) -> Void
    }

    let image: UIImage
    var pick: Pick?
    @Environment(\.dismiss) private var dismiss
    @State private var spot: CGPoint?

    var body: some View {
        ZoomingImage(image: image, spot: pick == nil ? .constant(nil) : $spot, picking: pick != nil)
            .ignoresSafeArea()
            .background(.black)
            .sensoryFeedback(.selection, trigger: spot)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.bold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .padding()
            .accessibilityLabel("Close")
        }
        .overlay(alignment: .bottom) {
            if let pick {
                VStack(spacing: 10) {
                    Text(spot == nil ? "Tap where Guide should act. Pinch to zoom in." : "Tap again to move it.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    Button {
                        guard let spot else { return }
                        pick.done(spot)
                        dismiss()
                    } label: {
                        Text(pick.verb).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .disabled(spot == nil)
                }
                .padding(16)
                .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .preferredColorScheme(.dark)
    }
}
