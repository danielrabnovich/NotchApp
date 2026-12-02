import NotchSync
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Add to Today" in the share sheet: a page from Safari, text from anywhere.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let context = extensionContext
        let items = context?.inputItems as? [NSExtensionItem] ?? []
        Task { [weak self] in
            let shared = await SharedThing.from(items)
            guard let self else { return }
            let host = UIHostingController(rootView: ShareView(thing: shared, finish: {
                context?.completeRequest(returningItems: nil)
            }))
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }
    }
}

/// What was shared, made into a task's title and link.
struct SharedThing {
    var title = ""
    var link: URL?

    @MainActor
    static func from(_ items: [NSExtensionItem]) async -> SharedThing {
        var thing = SharedThing()
        for item in items {
            // Safari puts the page's title here.
            if thing.title.isEmpty, let text = item.attributedContentText?.string, !text.isEmpty { thing.title = text }
            for provider in item.attachments ?? [] {
                if thing.link == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    thing.link = await load(URL.self, from: provider)
                } else if thing.title.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    thing.title = await load(String.self, from: provider) ?? ""
                }
            }
        }
        thing.title = thing.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if thing.title.isEmpty, let link = thing.link { thing.title = link.host(percentEncoded: false) ?? link.absoluteString }
        // Text that is itself a link.
        if thing.link == nil, let url = URL(string: thing.title), url.scheme?.hasPrefix("http") == true { thing.link = url }
        return thing
    }

    @MainActor
    private static func load<T: _ObjectiveCBridgeable & Sendable>(_ type: T.Type, from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { value, _ in continuation.resume(returning: value) }
        }
    }
}

struct ShareView: View {
    enum Destination: String, CaseIterable { case task = "Task", note = "Note" }

    @State var thing: SharedThing
    let finish: () -> Void
    @State private var destination: Destination = .task
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Picker("Add as", selection: $destination) {
                    ForEach(Destination.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section {
                    TextField(destination == .task ? "Task" : "Text", text: $thing.title, axis: .vertical)
                        .focused($focused)
                        .lineLimit(1...6)
                    if destination == .task, let due = DueDates.extract(from: thing.title).due {
                        Label(due.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                            .foregroundStyle(.tint)
                    }
                } footer: {
                    Text(destination == .task
                         ? "Add a time to make it due: “tomorrow 9am”. It shows up in your Mac's notch too."
                         : "Added at the end of your note, the same one as on your Mac's notch.")
                }
                if let link = thing.link {
                    Section("Link") {
                        Text(link.absoluteString).lineLimit(2).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(destination == .task ? "Add to Today" : "Add to Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel, action: finish) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark") {
                        switch destination {
                        case .task:
                            TaskFile.add(thing.title, link: thing.link, linkKind: thing.link == nil ? nil : "web")
                        case .note:
                            let link = thing.link.map(\.absoluteString)
                            NoteFile.append([thing.title, link].compactMap { $0 }.filter { !$0.isEmpty }
                                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " "))
                        }
                        finish()
                    }
                    .disabled(thing.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}
