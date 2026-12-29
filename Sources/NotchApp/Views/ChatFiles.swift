import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What went with a message of yours: its pictures as pictures, other files as cards. A click looks
/// at one full size. Used by the chat window and Your Data.
struct SentFiles: View {
    let files: [SentFile]
    /// The files themselves while the chat has them; the kept copies are read otherwise.
    var attachments: [ChatAttachment] = []
    /// Still being read.
    var unread: [URL] = []

    private static let tile: CGFloat = 100
    private static let gap: CGFloat = 5

    var body: some View {
        let pictures = files.filter { $0.picture != nil }
        let others = files.filter { $0.picture == nil }
        VStack(alignment: .trailing, spacing: Self.gap) {
            if pictures.count == 1, let only = pictures.first {
                picture(only, size: ChatPictures.fit(width: only.width, height: only.height, in: CGSize(width: 260, height: 220)))
            } else {
                // Rows of up to three (four as a square), on the right as your messages are.
                let across = pictures.count == 4 ? 2 : 3
                ForEach(Array(stride(from: 0, to: pictures.count, by: across)), id: \.self) { start in
                    HStack(spacing: Self.gap) {
                        ForEach(pictures[start..<min(start + across, pictures.count)], id: \.picture) {
                            picture($0, size: CGSize(width: Self.tile, height: Self.tile))
                        }
                    }
                }
            }
            ForEach(Array(others.enumerated()), id: \.offset) { _, file in FileCard(file: file) }
            ForEach(unread, id: \.self) { url in FileCard(file: SentFile(name: url.lastPathComponent, path: url.path), loading: true) }
        }
    }

    private func picture(_ file: SentFile, size: CGSize) -> some View {
        var data: Data?
        if let a = attachments.first(where: { $0.id == file.picture }), case .image(let jpeg) = a.content { data = jpeg }
        return SentPicture(file: file, data: data, size: size)
    }
}

/// A picture in the conversation, with rounded corners as Messages has them.
private struct SentPicture: View {
    let file: SentFile
    let data: Data?
    let size: CGSize
    @State private var image: NSImage?
    @State private var missing = false
    @State private var hovering = false

    init(file: SentFile, data: Data?, size: CGSize) {
        self.file = file
        self.data = data
        self.size = size
        _image = State(initialValue: file.picture.flatMap(ChatPictures.cached))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        if missing {
            FileCard(file: file)
        } else {
            Button(action: look) {
                ZStack {
                    shape.fill(.white.opacity(0.07))
                    if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(.white.opacity(hovering ? 0.35 : 0.14), lineWidth: 0.5))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .help(file.name)
            .accessibilityLabel("Picture: \(file.name)")
            .contextMenu {
                Button("Quick Look", action: look)
                Button("Copy Picture", action: copy)
                if let original = file.original {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([original]) }
                }
            }
            .task(id: file.picture) {
                guard image == nil, let id = file.picture else { return }
                let data = data
                let made = await Task.detached(priority: .userInitiated) { Box(image: ChatPictures.preview(id, data: data)) }.value.image
                withAnimation(.easeOut(duration: 0.15)) { image = made }
                missing = made == nil
            }
        }
    }

    /// Made on one thread and only then handed over.
    private struct Box: @unchecked Sendable { let image: NSImage? }

    private func look() {
        let file = file, data = data
        Task {
            if let url = await Task.detached(priority: .userInitiated, operation: { ChatPictures.viewable(file, data: data) }).value {
                QuickLookPreview.shared.show([url])
            }
        }
    }

    private func copy() {
        let file = file, data = data
        Task {
            let jpeg = await Task.detached(priority: .userInitiated) { data ?? file.picture.flatMap(ChatPictures.data) }.value
            guard let jpeg, let image = NSImage(data: jpeg) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            Haptics.tap()
        }
    }
}

/// A file that isn't a picture, or one whose picture is gone: its icon, name, kind and size.
struct FileCard: View {
    let file: SentFile
    var loading = false
    @State private var hovering = false

    var body: some View {
        let original = loading ? nil : file.original
        Button { if let original { QuickLookPreview.shared.show([original]) } } label: {
            HStack(spacing: 8) {
                if loading {
                    ThinkingRing(size: 16, speed: 0.9, disc: false).frame(width: 26, height: 26)
                } else {
                    Image(nsImage: Self.icon(file)).resizable().frame(width: 26, height: 26)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(ChatAttachments.shortName(file.name, limit: 30))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(loading ? "Reading…" : file.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 12)
            .frame(height: 42)
            // As wide as its name, which is shortened to fit the narrowest window.
            .fixedSize()
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(hovering && original != nil ? 0.13 : 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(original?.path ?? file.name)
        .accessibilityLabel("File: \(file.name)")
        .contextMenu {
            if let original {
                Button("Quick Look") { QuickLookPreview.shared.show([original]) }
                Button("Open") { NSWorkspace.shared.open(original) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([original]) }
            }
        }
    }

    static func icon(_ file: SentFile) -> NSImage {
        if let original = file.original { return NSWorkspace.shared.icon(forFile: original.path) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: (file.name as NSString).pathExtension) ?? .data)
    }
}

/// In the field, over the words: what goes with the next message, each with a way to take it off.
struct AttachmentTray: View {
    let attachments: [ChatAttachment]
    let reading: [URL]
    /// The tiles' corners, nested in the field's.
    let radius: CGFloat
    let remove: (UUID) -> Void

    static let side: CGFloat = 54

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    AttachmentTile(attachment: attachment, radius: radius) { remove(attachment.id) }
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                ForEach(reading, id: \.self) { url in
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.white.opacity(0.07))
                        .frame(width: Self.side, height: Self.side)
                        .overlay(ThinkingRing(size: 16, speed: 0.9, disc: false))
                        .help("Reading \(url.lastPathComponent)")
                        .accessibilityLabel("Reading \(url.lastPathComponent)")
                        .transition(.opacity)
                }
            }
        }
        .frame(height: Self.side)
    }
}

private struct AttachmentTile: View {
    let attachment: ChatAttachment
    let radius: CGFloat
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if attachment.isImage { picture } else { file }
        }
        .frame(height: AttachmentTray.side)
        .background(shape.fill(.white.opacity(0.08)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(hovering ? 0.3 : 0.14), lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .heavy))
                    .foregroundStyle(.white.opacity(hovering ? 1 : 0.85))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(.black.opacity(0.7)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                    .padding(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(attachment.name)")
            .help("Remove")
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(attachment.trimmed ? "\(attachment.name): too long to send whole, so the model gets the first \(ChatAttachments.textLimit.formatted()) characters."
                                  : attachment.name)
    }

    @ViewBuilder private var picture: some View {
        if let image = ChatPictures.cached(attachment.id) ?? full {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: AttachmentTray.side, height: AttachmentTray.side)
                .accessibilityLabel("Picture: \(attachment.name)")
        }
    }

    private var full: NSImage? { if case .image(let data) = attachment.content { NSImage(data: data) } else { nil } }

    private var file: some View {
        let sent = SentFile(attachment)
        return HStack(spacing: 7) {
            Image(nsImage: FileCard.icon(sent)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(attachment.trimmed ? "Only the start goes" : sent.detail)
                    .font(.system(size: 10))
                    .foregroundStyle(attachment.trimmed ? AnyShapeStyle(.orange.opacity(0.9)) : AnyShapeStyle(.white.opacity(0.5)))
                    .lineLimit(1)
            }
            .frame(width: 96, alignment: .leading)
        }
        .padding(.leading, 8)
        // Clear of the remove button.
        .padding(.trailing, 20)
    }
}
