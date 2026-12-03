import SwiftUI

/// The notch's note: one page of text, the same on the Mac, opened from its card in Today. The menu
/// copies or shares it, turns it into tasks (through Ramble's review), or clears it with an undo.
struct NotesView: View {
    @Environment(NoteStore.self) private var store
    @FocusState private var editing: Bool
    @State private var makingTasks = false
    @State private var cleared: String?

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 14) {
            TextEditor(text: $store.text)
                .focused($editing)
                .font(.body.monospaced())
                .lineSpacing(3)
                .scrollDismissesKeyboard(.interactively)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(NP.panel, in: .rect(cornerRadius: NP.radius, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if store.text.isEmpty {
                        Text("Jot something down. It's in your Mac's notch too.")
                            .font(.body.monospaced())
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 17).padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, NP.side - 6)
                .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .background(NP.background)
        .navigationTitle("Note")
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) { menu }
        }
        .onAppear {
            // Opened to write in: an empty note starts with the keyboard up.
            if store.text.isEmpty { editing = true }
        }
        .overlay(alignment: .bottom) {
            if let cleared {
                Toast(text: "Note cleared", symbol: "trash", action: ("Undo", {
                    store.text = cleared
                    withAnimation(.snappy) { self.cleared = nil }
                }))
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $makingTasks) {
            RambleSheet(seed: store.text).presentationDetents([.large])
        }
        .animation(.snappy, value: editing)
    }

    private var subtitle: String {
        let words = store.text.split { $0.isWhitespace || $0.isNewline }.count
        if words == 0 { return "Empty · syncs with your Mac" }
        let edited = store.note.modified > .distantPast ? " · edited \(store.note.modified.formatted(.relative(presentation: .named)))" : ""
        return "\(words) word\(words == 1 ? "" : "s")\(edited)"
    }

    @ViewBuilder private var menu: some View {
        Group {
            if editing {
                Button {
                    Haptics.tap()
                    editing = false
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                }
                .accessibilityLabel("Hide keyboard")
            }
            Menu {
                Button("Make Tasks from Note", systemImage: "checklist") {
                    editing = false
                    makingTasks = true
                }
                .disabled(store.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Divider()
                Button("Copy All", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = store.text
                    Haptics.success()
                }
                ShareLink(item: store.text) { Label("Share", systemImage: "square.and.arrow.up") }
                Divider()
                Button("Clear Note", systemImage: "trash", role: .destructive) { clear() }
            } label: {
                Image(systemName: "ellipsis")
            }
            .disabled(store.text.isEmpty)
            .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })
        }
    }

    private func clear() {
        let old = store.text
        Haptics.remove()
        store.text = ""
        withAnimation(.snappy) { cleared = old }
        Task {
            try? await Task.sleep(for: .seconds(5))
            if cleared == old { withAnimation(.snappy) { cleared = nil } }
        }
    }
}
