import NotchSync
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// The Shelf across devices, in the Clipboard tab: what a Mac sent with Send to iPhone (tap to
/// look, hold to share or remove), and Photos and Files buttons to put things on the Mac's Shelf.
struct ShelfSection: View {
    @Environment(DropStore.self) private var drops
    @Environment(MacStore.self) private var macs
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var preview: URL?
    @State private var note: String?

    var body: some View {
        TitledSection(header: Header("Shelf", detail: drops.received.isEmpty ? nil : "\(drops.received.count)")) {
            VStack(spacing: NP.gap) {
                if !drops.received.isEmpty || !drops.sending.isEmpty {
                    RowGroup(data: rows, inset: 64) { row in
                        switch row {
                        case .file(let file):
                            Button {
                                Haptics.tap()
                                preview = file.url
                            } label: {
                                TileRow(symbol: Self.symbol(file.url), color: NP.files, title: file.name, subtitle: "From your Mac") {
                                    Text(file.date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                                        .font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                ShareLink(item: file.url) { Label("Share…", systemImage: "square.and.arrow.up") }
                                Button("Remove", systemImage: "trash", role: .destructive) { drops.remove(file) }
                            }
                        case .sending(let drop):
                            TileRow(symbol: "arrow.up.circle", color: NP.files, title: drop.name, subtitle: "Sending to your Mac…", dimmed: true) {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                }
                Panel {
                    HStack(spacing: 12) {
                        GlyphTile(symbol: "tray.and.arrow.up.fill", color: NP.files)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Send to Mac").font(.headline)
                            Text(note ?? "Onto \(macs.mac?.name ?? "your Mac")'s Shelf, up to 40 MB, through your iCloud.")
                                .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        PhotosPicker(selection: $photos, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) {
                            Image(systemName: "photo.on.rectangle").font(.body.weight(.semibold)).frame(width: 34, height: 34)
                        }
                        .buttonStyle(.bordered).buttonBorderShape(.circle)
                        .accessibilityLabel("Send Photos")
                        Button { importing = true } label: {
                            Image(systemName: "folder").font(.body.weight(.semibold)).frame(width: 34, height: 34)
                        }
                        .buttonStyle(.bordered).buttonBorderShape(.circle)
                        .accessibilityLabel("Send Files")
                    }
                    .tint(NP.files)
                }
                .disabled(macs.mac == nil)
            }
        }
        .animation(.snappy, value: drops.received)
        .animation(.snappy, value: drops.sending)
        .quickLookPreview($preview, in: drops.received.map(\.url))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { sent(await drops.send(urls, to: macs.mac?.id), of: urls.count) }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { await sendPhotos(items) }
        }
    }

    private enum Row: Identifiable {
        case file(DropStore.Received)
        case sending(SyncDrop)
        var id: String {
            switch self {
            case .file(let f): f.url.absoluteString
            case .sending(let d): d.id.uuidString
            }
        }
    }

    private var rows: [Row] { drops.sending.map(Row.sending) + drops.received.prefix(8).map(Row.file) }

    private func sendPhotos(_ items: [PhotosPickerItem]) async {
        var count = 0
        for (i, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type = item.supportedContentTypes.first
            let ext = type?.preferredFilenameExtension ?? "jpg"
            let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: ".")
            count += await drops.send(data, named: "\(type?.conforms(to: .movie) == true ? "Video" : "Photo") \(stamp)\(items.count > 1 ? " \(i + 1)" : "").\(ext)",
                                to: macs.mac?.id)
        }
        sent(count, of: items.count)
    }

    private func sent(_ count: Int, of total: Int) {
        if count > 0 { Haptics.send() }
        note = count == total ? nil : count == 0 ? "That didn't go: files over 40 MB go by AirDrop." : "\(total - count) didn't go: over 40 MB."
    }

    static func symbol(_ url: URL) -> String {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true { return "photo" }
        if type?.conforms(to: .movie) == true { return "film" }
        if type?.conforms(to: .pdf) == true { return "doc.richtext" }
        if type?.conforms(to: .archive) == true { return "doc.zipper" }
        return "doc"
    }
}
