import SwiftUI

@MainActor
final class FloatingNote: NSObject, NSWindowDelegate {
    static let shared = FloatingNote()
    private var panel: NSPanel?
    private var tab: NSPanel?

    func show() {
        tab?.orderOut(nil)
        if panel == nil {
            let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 390, height: 330),
                                 styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            window.title = "Scratchpad"
            window.level = .floating
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: FloatingEditor())
            window.contentMinSize = CGSize(width: 325, height: 165)
            window.center()
            window.setFrameAutosaveName("FloatingScratchpad")
            window.delegate = self
            panel = window
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel, panel.isVisible, let screen = panel.screen, NSEvent.pressedMouseButtons == 1 else { return }
        let frame = screen.visibleFrame
        guard panel.frame.minX <= frame.minX + 2 || panel.frame.maxX >= frame.maxX - 2 else { return }
        // Finish the drag before hiding the panel.
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(checkEdge), object: nil)
        perform(#selector(checkEdge), with: nil, afterDelay: 0.15)
    }

    @objc private func checkEdge() {
        guard let panel, panel.isVisible, let frame = panel.screen?.visibleFrame else { return }
        if NSEvent.pressedMouseButtons != 0 {
            perform(#selector(checkEdge), with: nil, afterDelay: 0.15)
        } else if panel.frame.minX <= frame.minX + 2 || panel.frame.maxX >= frame.maxX - 2 {
            dock(left: panel.frame.midX < frame.midX)
        }
    }

    func dock(left: Bool) {
        guard let panel, let frame = panel.screen?.visibleFrame else { return }
        let rect = CGRect(x: left ? frame.minX : frame.maxX - 32,
                          y: min(frame.maxY - 64, max(frame.minY, panel.frame.midY - 32)), width: 32, height: 64)
        let edge = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        edge.level = .floating
        edge.hidesOnDeactivate = false
        edge.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        edge.isOpaque = false
        edge.backgroundColor = .clear
        edge.contentView = NSHostingView(rootView: Button { FloatingNote.shared.show() } label: {
            Image(systemName: "note.text").frame(width: 32, height: 64)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityLabel("Reopen scratchpad").help("Reopen scratchpad"))
        panel.orderOut(nil)
        tab?.orderOut(nil)
        tab = edge
        edge.orderFrontRegardless()
    }
}

private struct FloatingEditor: View {
    @ObservedObject var store = ScratchpadStore.shared
    @State private var preview = false
    @State private var error = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Mode", selection: $preview) {
                    Text("Write").tag(false)
                    Text("Preview").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button { export() } label: { Image(systemName: "square.and.arrow.up") }
                    .help("Export Markdown").accessibilityLabel("Export Markdown")
                ForEach([true, false], id: \.self) { left in
                    Button { FloatingNote.shared.dock(left: left) } label: {
                        Image(systemName: left ? "sidebar.left" : "sidebar.right")
                    }.help(left ? "Dock left" : "Dock right").accessibilityLabel(left ? "Dock left" : "Dock right")
                }
            }.padding(10)
            Divider()
            if preview {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        let lines = store.text.components(separatedBy: "\n")
                        ForEach(lines.indices, id: \.self) { i in
                            MarkdownLine(line: lines[i])
                        }
                    }.textSelection(.enabled).padding()
                }
            } else {
                TextEditor(text: $store.text).font(.body).scrollContentBackground(.hidden)
                    .padding(8).accessibilityLabel("Scratchpad Markdown")
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).padding(6) }
        }
    }

    private func export() {
        let save = NSSavePanel()
        save.nameFieldStringValue = "Scratchpad.md"
        guard save.runModal() == .OK, let url = save.url else { return }
        do { try store.text.write(to: url, atomically: true, encoding: .utf8); error = "" }
        catch { self.error = error.localizedDescription }
    }
}

/// Preserve line breaks while giving common Markdown blocks their own SwiftUI typography.
private struct MarkdownLine: View {
    let line: String

    var body: some View {
        let markers = ["### ", "## ", "# ", "- [ ] ", "- [x] ", "- ", "* ", "> "]
        let marker = markers.first(where: { line.hasPrefix($0) }) ?? ""
        let content = String(line.dropFirst(marker.count))
        let parsed = try? AttributedString(markdown: content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        HStack(alignment: .firstTextBaseline) {
            switch marker {
            case "- [ ] ": Image(systemName: "square")
            case "- [x] ": Image(systemName: "checkmark.square.fill")
            case "- ", "* ": Text("•")
            case "> ": Text("▏").foregroundStyle(.secondary)
            default: EmptyView()
            }
            Text(parsed ?? AttributedString(content))
                .font(marker == "# " ? .title.bold() : marker == "## " ? .title2.bold() : marker == "### " ? .headline : .body)
                .strikethrough(marker == "- [x] ")
        }.frame(minHeight: 12)
    }
}
