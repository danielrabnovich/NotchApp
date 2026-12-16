import AppKit

/// Explicit shortcut only. Never reads the whole field or uses the clipboard.
@MainActor
enum SnippetExpansion {
    static func replacement(_ selection: String, items: [LauncherItem]) -> String? {
        let words = selection.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard let key = words.first, key.first == ";",
              let item = items.first(where: { $0.kind == .snippet && $0.keyword.lowercased() == key.dropFirst().lowercased() }),
              item.needsInput == (words.count == 2) else { return nil }
        return item.expanded(input: words.count == 2 ? String(words[1]) : "")
    }

    static func expand() {
        func notice(_ message: String) {
            ActivityCenter.shared.show(.notice(title: "Expand Snippet", detail: message, icon: "text.quote", tone: .warning), for: 3)
        }
        guard AXIsProcessTrusted() else { notice("Allow Accessibility in System Settings"); return }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, key as CFString, &value)
            return value
        }
        guard let element = read(root, kAXFocusedUIElementAttribute), CFGetTypeID(element) == AXUIElementGetTypeID() else {
            notice("Focus an editable text field"); return
        }
        let field = element as! AXUIElement
        guard read(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              let selected = read(field, kAXSelectedTextAttribute) as? String,
              let text = replacement(selected, items: LauncherLibrary.shared.items) else {
            notice("Select ;keyword and any required input"); return
        }
        guard AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success else {
            notice("This field doesn’t support replacement")
            return
        }
    }
}
