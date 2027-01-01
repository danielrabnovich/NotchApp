import AppKit
import SwiftUI

/// Asking Guide in writing: a field that drops out of the notch (under Guide's strip, if it's up).
/// It takes the keyboard without taking the app in front out of the front, so Guide still looks at
/// that app. Return asks; Esc, or clicking anywhere else, puts it away.
@MainActor
final class GuideTypeBox {
    static let shared = GuideTypeBox()
    private var panel: TypePanel?

    var isOpen: Bool { panel != nil }

    func toggle() { isOpen ? close() : open() }

    func open() {
        guard AppSettings.shared.guideEnabled else {
            GuideStore.shared.keyDown() // says Guide is off, and where to turn it on
            return
        }
        close()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.hasNotch }) ?? NSScreen.screens.first(where: { NSPointInRect(mouse, $0.frame) }) ?? NSScreen.main
        else { return }
        let width = ActivityCenter.bannerWidth(notchWidth: screen.notchSize.width) + 40
        let height: CGFloat = 48
        // Under the notch, and under the strip when Guide is showing something.
        let top = screen.frame.maxY - screen.notchSize.height - (GuideStrip.shared.showing ? GuideStrip.height : 0) - 8
        let frame = NSRect(x: screen.notchCenterX - width / 2, y: top - height, width: width, height: height)
        let waiting = if case .waiting = GuideStore.shared.phase { true } else { false }
        let panel = TypePanel(frame: frame, prompt: waiting ? "Stuck? Ask about this step" : "Ask about your screen")
        self.panel = panel
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        panel.orderOut(nil)
    }

    fileprivate func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        close()
        guard !question.isEmpty else { return }
        GuideStore.shared.ask(typed: question)
    }
}

private final class TypePanel: NSPanel {
    init(frame: NSRect, prompt: String) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        appearance = NSAppearance(named: .darkAqua) // white on black: in light mode, selected text was white on pale blue
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = false
        let host = NSHostingView(rootView: TypeBoxView(prompt: prompt))
        host.frame = NSRect(origin: .zero, size: frame.size)
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { GuideTypeBox.shared.close() }
    override func resignKey() {
        super.resignKey()
        // Clicked away: they've changed their mind.
        DispatchQueue.main.async { if GuideTypeBox.shared.isOpen { GuideTypeBox.shared.close() } }
    }
}

private struct TypeBoxView: View {
    let prompt: String
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "cursorarrow.rays")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(.white.opacity(0.5)))
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white)
                .tint(Color.accentColor)
                .focused($focused)
                .onSubmit { GuideTypeBox.shared.send(text) }
            Text(text.isEmpty ? "esc" : "return")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .animation(.easeOut(duration: 0.12), value: text.isEmpty)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .padding(2)
        .onAppear { focused = true }
    }
}
