import AppKit
import SwiftUI

/// Borderless, transparent, non-activating panel that floats above the menu bar.
final class NotchPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        isOpaque = false
        appearance = NSAppearance(named: .darkAqua) // black whatever the Mac is, and so are its menus and selections
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
        // Re-applying the style after init is what actually registers the panel as non-activating
        // with the window server; without it, focusing the search bar activated the whole app,
        // and every open/close became an app switch (menu bar redraw and all) that dropped frames.
        styleMask = [.borderless, .nonactivatingPanel]
        becomesKeyOnlyIfNeeded = false
    }

    /// Escape that no text field handled (it travels up the responder chain to here).
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        MainActor.assumeIsolated { onCancel?() }
    }

    /// Typing that arrives before a text field has the keyboard (the search bar takes it once the
    /// notch has finished opening); returns whether it was kept.
    var onTypeAhead: ((NSEvent) -> Bool)?

    /// Keys nothing in the content handled reach the window. Esc there means back out (a window,
    /// unlike a text view, doesn't turn it into `cancelOperation` by itself); typing is kept for
    /// the search bar if it's about to take the keyboard.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { return cancelOperation(nil) }
        if MainActor.assumeIsolated({ onTypeAhead?(event) }) == true { return }
        super.keyDown(with: event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Moves to the tab before (-1) or after (1); returns whether the key was taken.
    var onStepTab: ((Int) -> Bool)?
    /// ⌘V: returns whether something other than words was taken.
    var onPaste: (() -> Bool)?

    /// ⌘, opens Settings. The app's menu only handles key equivalents while the app is active, and
    /// this panel deliberately never activates it, so the panel catches it itself.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // The next or previous tab, as in a browser: ⌃Tab and ⌃⇧Tab, or ⌘⇧] and ⌘⇧[. (⌘1–9
        // are the Shelf's quick paste and Search's actions.)
        let mods = flags.intersection([.command, .option, .control, .shift])
        let step: Int? = switch (event.keyCode, mods) {
        case (48, .control): 1
        case (48, [.control, .shift]): -1
        case (30, [.command, .shift]): 1
        case (33, [.command, .shift]): -1
        default: nil
        }
        if let step, MainActor.assumeIsolated({ onStepTab?(step) }) == true { return true }
        if flags == .command, event.charactersIgnoringModifiers == "," {
            MainActor.assumeIsolated {
                NotchPresenter.shared.primary?.close()
                SettingsWindowController.shared.show()
            }
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers == "v", MainActor.assumeIsolated({ onPaste?() }) == true { return true }
        // ⌘K and the shortcuts of what's highlighted in Search (⌘⇧C copies its path…).
        let key = event.charactersIgnoringModifiers ?? ""
        if MainActor.assumeIsolated({ EmojiPicker.shared.handle(key: key, modifiers: flags) || ActionPanel.shared.handle(key: key, modifiers: flags) }) {
            return true
        }
        // Only the modifiers people hold (digits can arrive marked as from the keypad).
        // ⌘1…⌘5 run the actions under the empty bar; with ⌥, first add instructions to it.
        let held = flags.intersection([.command, .option, .control, .shift])
        if held == .command || held == [.command, .option],
           let n = Int(event.charactersIgnoringModifiers ?? ""), (1...5).contains(n),
           MainActor.assumeIsolated({ AppActions.shared.shortcut?(n, held.contains(.option)) }) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // Allow the window to sit over the menu bar / notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Hosting view that reacts to the first click even while the app is in the background.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSScreen {
    var hasNotch: Bool { safeAreaInsets.top > 0 && auxiliaryTopLeftArea != nil }

    /// Size of the hardware notch, or a sensible fake-notch size for displays without one.
    var notchSize: CGSize {
        if hasNotch, let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea {
            return CGSize(width: frame.width - left.width - right.width, height: safeAreaInsets.top)
        }
        let menuBar = frame.maxY - visibleFrame.maxY
        return CGSize(width: 190, height: max(24, min(menuBar, 32)))
    }

    /// Horizontal centre of the notch in global screen coordinates.
    var notchCenterX: CGFloat {
        if hasNotch, let left = auxiliaryTopLeftArea {
            return frame.minX + left.width + notchSize.width / 2
        }
        return frame.midX
    }

    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
