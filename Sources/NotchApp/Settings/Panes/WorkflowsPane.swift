import SwiftUI
import UniformTypeIdentifiers

struct WorkflowsPane: View {
    @ObservedObject private var store = WorkflowStore.shared
    @State private var editing: NotchWorkflow?
    @State private var name = ""
    @State private var removal: UUID?

    var body: some View {
        SettingsPage(pane: .workflows) {
            if !store.status.isEmpty {
                Section { Label(store.status, systemImage: store.running ? "hourglass" : "info.circle") }
            }
            Section {
                ForEach($store.workflows) { $flow in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(flow.name).fontWeight(.medium).lineLimit(1)
                            Spacer()
                            Button("Run") { store.enqueue(flow) }.disabled(store.running)
                            Button("Edit") { editing = flow }
                            deleteButton(flow.id, name: flow.name)
                        }
                        if flow.trigger != .manual {
                            Toggle(flow.trigger == .wake ? "Run when Mac wakes" : "Run when \(flow.bundle) launches", isOn: $flow.enabled)
                        }
                        Text(flow.steps.map { $0.action.rawValue }.joined(separator: " → "))
                            .font(.callout).foregroundStyle(Ink.soft)
                    }
                }
                Button { editing = NotchWorkflow() } label: { Label("New Workflow", systemImage: "plus") }
            } header: { Text("Workflows") } footer: {
                FooterText("Type workflow in Search to run one. Automatic triggers start off. Run manually to test the steps before enabling them.")
            }
            Section {
                ForEach(store.layouts) { layout in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(layout.name).lineLimit(1)
                            Text("\(layout.windows.count) windows").font(.callout).foregroundStyle(Ink.soft)
                        }
                        Spacer()
                        Button("Restore") { store.restore(layout) }.disabled(store.running)
                        deleteButton(layout.id, name: layout.name)
                    }
                }
                HStack {
                    TextField("Layout name", text: $name)
                    Button("Save Visible Windows") {
                        let windows = WindowManager.capture()
                        guard !windows.isEmpty else { store.status = "No other app windows are visible."; return }
                        store.layouts.append(SavedLayout(name: trimmed, windows: windows))
                        store.status = "Saved \(trimmed)"
                        name = ""
                    }.disabled(trimmed.isEmpty || store.layouts.contains { $0.name.lowercased() == trimmed.lowercased() })
                }
            } header: { Text("Window layouts") } footer: {
                FooterText("Restore visible windows on this desktop with layout in Search. Requires Accessibility. Open the apps first. Closed windows can be matched to another window of the same app.")
            }
        }
        .sheet(item: $editing) { flow in WorkflowEditor(flow: flow, store: store) }
        .alert("Delete this item?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { id in
            Button("Delete", role: .destructive) {
                store.workflows.removeAll { $0.id == id }
                store.layouts.removeAll { $0.id == id }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func deleteButton(_ id: UUID, name: String) -> some View {
        Button { removal = id } label: { Image(systemName: "trash") }
            .accessibilityLabel("Delete \(name)").disabled(store.used(id) || store.running)
            .help(store.used(id) ? "Remove this layout from workflows first" : "Delete")
    }
}

struct WorkflowEditor: View {
    @State var flow: NotchWorkflow
    @ObservedObject var store: WorkflowStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let name = flow.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = store.workflows.contains { $0.id != flow.id && $0.name.lowercased() == name.lowercased() }
        VStack(alignment: .leading) {
            Text("Workflow").font(.title2.bold()).padding([.top, .horizontal])
            Form {
                Section {
                    TextField("Name", text: $flow.name)
                    Picker("Trigger", selection: $flow.trigger) {
                        ForEach(NotchWorkflow.Trigger.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if flow.trigger == .launch {
                        HStack {
                            Text(flow.bundle.isEmpty ? "Select an application" : flow.bundle).lineLimit(1)
                            Spacer()
                            Button("Choose…") {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.applicationBundle]
                                panel.allowsMultipleSelection = false
                                if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier { flow.bundle = id }
                            }
                        }
                    }
                }
                Section("Steps") {
                    ForEach($flow.steps) { $step in
                        stepEditor($step)
                    }
                    Button { flow.steps.append(.init()) } label: { Label("Add Step", systemImage: "plus") }
                }
            }.formStyle(.grouped)
            HStack {
                Text(duplicate ? "Name already used" : "Saving turns off automatic runs.").foregroundStyle(duplicate ? Ink.bad : Ink.soft)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    flow.name = name
                    flow.enabled = false
                    if let i = store.workflows.firstIndex(where: { $0.id == flow.id }) { store.workflows[i] = flow }
                    else { store.workflows.append(flow) }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                    .disabled(duplicate || name.isEmpty || (flow.trigger == .launch && flow.bundle.isEmpty) || !flow.steps.allSatisfy(store.valid))
            }.padding()
        }.frame(width: 490, height: 450)
    }

    private func stepEditor(_ binding: Binding<NotchWorkflow.Step>) -> some View {
        let step = binding.wrappedValue
        let i = flow.steps.firstIndex { $0.id == step.id } ?? 0
        return VStack(alignment: .leading) {
            HStack {
                Text("\(i + 1)").foregroundStyle(Ink.soft).monospacedDigit()
                Picker("Action", selection: Binding(get: { binding.wrappedValue.action }, set: {
                    binding.wrappedValue.action = $0
                    binding.wrappedValue.value = ""
                })) {
                    ForEach(NotchWorkflow.Action.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
                Spacer()
                Button { flow.steps.swapAt(i, i - 1) } label: { Image(systemName: "arrow.up") }
                    .accessibilityLabel("Move up").disabled(i == 0)
                Button { flow.steps.swapAt(i, i + 1) } label: { Image(systemName: "arrow.down") }
                    .accessibilityLabel("Move down").disabled(i + 1 >= flow.steps.count)
                Button { flow.steps.removeAll { $0.id == step.id } } label: { Image(systemName: "minus.circle") }
                    .accessibilityLabel("Remove step").disabled(flow.steps.count == 1)
            }
            switch step.action {
            case .note: EmptyView()
            case .append: TextField("Text to append", text: binding.value, axis: .vertical)
            case .theme:
                Picker("Theme", selection: binding.value) {
                    Text("Choose…").tag("")
                    ForEach(store.themes) { Text($0.name).tag($0.id.uuidString) }
                }
            case .layout:
                Picker("Layout", selection: binding.value) {
                    Text(store.layouts.isEmpty ? "Save a layout first" : "Choose…").tag("")
                    ForEach(store.layouts) { Text($0.name).tag($0.id.uuidString) }
                }
            }
        }
    }
}
