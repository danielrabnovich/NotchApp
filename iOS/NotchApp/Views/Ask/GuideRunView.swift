import LocalAuthentication
import NotchSync
import SwiftUI
import UserNotifications

/// A Guide run on the Mac, as the phone follows it: the screen with what it's about to press
/// outlined, what it'll do in a sentence, and the buttons to OK it, skip it, take over or stop.
struct GuideRunView: View {
    @Environment(AskStore.self) private var asks
    let request: SyncRequest
    let reply: SyncReply?
    /// The step just answered here, until the Mac moves on.
    @State private var answered: Int?
    @State private var answerText = ""
    @State private var zoomed = false
    @State private var correcting = false
    @State private var correction = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Guide on your Mac", systemImage: "cursorarrow.click.2")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if let step = reply?.guide, step.number > 0, !step.isFinal {
                    Text("Step \(step.number)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.tertiary)
                    Button("Stop", role: .destructive) { answer(step, .stop) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                        .padding(.leading, 4)
                }
            }
            if let step = reply?.guide {
                content(step)
            } else if let reply, reply.state == .failed {
                Text(reply.text).foregroundStyle(.secondary)
            } else {
                Label("Waiting for your Mac…", systemImage: "ellipsis")
                    .symbolEffect(.variableColor.iterative)
                    .font(.subheadline).foregroundStyle(.secondary)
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
        .fullScreenCover(isPresented: $zoomed) {
            if let data = reply?.guide?.image, let image = UIImage(data: data) { ScreenViewer(image: image) }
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
                .foregroundStyle(step.kind == .failed ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let files = step.files, !files.isEmpty, !step.isFinal {
            FileList(files: files, destination: step.target)
        }
        if let typing = step.typing, !step.isFinal {
            Label("Types “\(typing)”", systemImage: "keyboard")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if step.risky, step.awaiting {
            Label("This may not be undoable. Check the picture before you OK it.", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(.red)
        }

        controls(step)

        if !step.log.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(step.log.enumerated()), id: \.offset) { i, line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 18, alignment: .trailing)
                            Text(line).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Steps so far · \(step.log.count)").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            .tint(.secondary)
        }
    }

    @ViewBuilder private func controls(_ step: GuideStep) -> some View {
        if step.isFinal {
            EmptyView()
        } else if step.awaiting, answered != step.number {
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
                    .tint(step.risky ? .red : .accentColor)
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
                Text(answered == step.number && step.awaiting ? "Sending to your Mac…"
                     : step.automatic ? "Doing the safe steps without asking" : "Working on your Mac…")
                    .font(.subheadline).foregroundStyle(.secondary)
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
    private func approve(_ step: GuideStep, _ decision: GuideAnswer.Decision) async {
        if step.risky || decision == .approveSafe {
            let reason = step.risky ? "OK a step that may not be undoable" : "Let Guide take safe steps without asking"
            guard await Self.confirmOwner(reason) else { return }
        }
        answer(step, decision)
    }

    private func answer(_ step: GuideStep, _ decision: GuideAnswer.Decision, text: String? = nil) {
        if decision == .stop { Haptics.remove() } else { Haptics.send() }
        answered = step.number
        asks.answerGuide(request, step: step.number, decision, text: text)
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
        case .done: NP.calm
        case .failed: NP.now
        case .stopped: .secondary
        case .handoff, .ask: .orange
        default: step.risky ? .red : Color.accentColor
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
                Text("and \(files.count - 8) more").font(.subheadline).foregroundStyle(.secondary)
            }
            if let destination {
                Label(destination, systemImage: "arrow.turn.down.right")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// The Mac's screen, full size, to pinch and pan.
private struct ScreenViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .frame(width: geo.size.width * scale * pinch)
                    .frame(minHeight: geo.size.height)
            }
            .scrollIndicators(.hidden)
        }
        .defaultScrollAnchor(.center)
        .background(.black)
        .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in scale = min(max(scale * value.magnification, 1), 5) })
        .onTapGesture(count: 2) { withAnimation(.snappy) { scale = scale > 1 ? 1 : 2.5 } }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.bold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .padding()
            .accessibilityLabel("Close")
        }
        .preferredColorScheme(.dark)
    }
}

/// A notification when a Guide step needs you and the app isn't open, and when a run ends.
@MainActor
enum GuideAlerts {
    private static var told: Set<String> = []

    static func check(_ replies: [SyncReply]) {
        for reply in replies {
            guard let step = reply.guide else { continue }
            let id = "guide-\(reply.id.uuidString)"
            if !step.awaiting && !step.isFinal {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
                continue
            }
            let key = "\(reply.id)-\(step.number)-\(step.kind.rawValue)"
            guard !told.contains(key) else { continue }
            told.insert(key)
            guard UIApplication.shared.applicationState != .active else { continue }
            let content = UNMutableNotificationContent()
            switch step.kind {
            case .done: content.title = "Guide is done"
            case .failed, .stopped: content.title = "Guide stopped"
            case .handoff: content.title = "Your turn on your Mac"
            case .ask: content.title = "Guide has a question"
            default: content.title = step.risky ? "Guide needs your OK (check this one)" : "Guide needs your OK"
            }
            content.body = step.say
            content.sound = .default
            content.threadIdentifier = "guide"
            content.interruptionLevel = step.isFinal ? .active : .timeSensitive
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    /// Asked when a run starts, so its steps can reach you with the app closed.
    static func ask() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }
}
