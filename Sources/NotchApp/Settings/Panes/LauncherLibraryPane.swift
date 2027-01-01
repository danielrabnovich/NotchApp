import SwiftUI

struct LauncherLibraryPane: View {
    @ObservedObject private var library = LauncherLibrary.shared
    @State private var editing: LauncherItem?
    @State private var deleting: LauncherItem?

    var body: some View {
        SettingsPage(pane: .library) {
            Section("Expand selected text") {
                Button("Configure Keyboard Shortcut…") { SettingsRouter.shared.pane = .shortcuts }
                Text("Assign Expand selected snippet under Actions. Select ;intro Alex in an editable field and press your shortcut. Requires Accessibility and a saved intro snippet with {query}.").foregroundStyle(Ink.soft)
            }
            ForEach(LauncherItem.Kind.allCases, id: \.self) { kind in
                let entries = library.items.filter { $0.kind == kind }
                Section {
                    if entries.isEmpty {
                        let starter = kind == .snippet
                            ? LauncherItem(kind: kind, keyword: "intro", content: "Hi {query},\n\nThanks for reaching out. How can I help?")
                            : LauncherItem(kind: kind, keyword: "docs", content: "https://developer.apple.com/search/?q={query}")
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(kind == .snippet ? "Personal greeting" : "Apple Developer search")
                                    .font(.body.weight(.medium))
                                Text(starter.invocation + (kind == .snippet ? " Alex" : " Swift"))
                                    .monospaced().foregroundStyle(Ink.soft)
                            }
                            Spacer()
                            Button("Use Example") { editing = starter }
                        }
                    }
                    ForEach(entries) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.invocation).monospaced().lineLimit(1)
                                Text(verbatim: item.content).foregroundStyle(Ink.soft).lineLimit(1)
                            }
                            Spacer()
                            Button("Edit") { editing = item }
                            Button { deleting = item } label: { Image(systemName: "trash") }
                                .accessibilityLabel("Delete \(item.invocation)")
                        }
                    }
                    Button { editing = LauncherItem(kind: kind) } label: {
                        Label("New \(kind.rawValue)", systemImage: "plus")
                    }
                } header: {
                    Label(kind.rawValue + "s", systemImage: kind.icon)
                } footer: {
                    FooterText(kind == .snippet ? "Return copies the text to your clipboard. Clipboard history may keep a copy."
                         : "Return opens the link in your browser. The website receives any search terms.")
                }
            }
        }
        .sheet(item: $editing) { item in
            LibraryEditor(item: item, library: library)
        }
        .alert("Delete \(deleting?.invocation ?? "")?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { item in
            Button("Delete", role: .destructive) { library.remove(item) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct LibraryEditor: View {
    @State var item: LauncherItem
    @ObservedObject var library: LauncherLibrary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let snippet = item.kind == .snippet
        let error = item.validationError(in: library.items)
        VStack(alignment: .leading, spacing: 14) {
            Label(item.kind.rawValue, systemImage: item.kind.icon).font(.title2.bold())
            HStack {
                Text(item.kind.prefix).monospaced()
                TextField("Keyword", text: $item.keyword)
            }
            if snippet {
                TextEditor(text: $item.content)
                    .font(.body)
                    .frame(height: 120)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
                    .accessibilityLabel("Snippet text")
                Text("Use {date}, {time} or {query} for text you type after the keyword. Avoid storing secrets here.")
            } else {
                TextField("https://example.com/search?q={query}", text: $item.content)
                Text("Use {query} for a search term, or enter a fixed HTTPS address.")
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Ink.bad)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.invocation + (item.needsInput ? " Swift" : "")).monospaced().bold()
                    Text(verbatim: snippet ? item.expanded(input: "Swift") : item.destination(input: "Swift")?.absoluteString ?? "")
                        .foregroundStyle(Ink.soft).lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { library.save(item); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(error != nil)
            }
        }
        .padding(24).frame(width: 460)
    }
}
