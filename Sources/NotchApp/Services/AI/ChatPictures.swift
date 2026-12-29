import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A file that went with a message, as it's shown and kept: enough to draw it, open it again and,
/// for a picture, find the copy kept with the chat.
struct SentFile: Codable, Equatable {
    var name: String
    /// Where it was, to open it from; nil for something pasted, which had no file of its own.
    var path: String? = nil
    /// The picture's copy in `ChatPictures`.
    var picture: UUID? = nil
    /// That copy's size in pixels, so its room is right before it's read.
    var width: Int? = nil
    var height: Int? = nil
    var bytes: Int64? = nil

    /// The file itself, if it's still where it was.
    var original: URL? {
        path.map { URL(fileURLWithPath: $0) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// "PDF · 240 KB"
    var detail: String {
        let ext = (name as NSString).pathExtension
        let kind = ext.isEmpty || ext.count > 8 ? "File" : ext.uppercased()
        return bytes.map { kind + " · " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? kind
    }
}

extension SentFile {
    init(_ attachment: ChatAttachment) {
        // A pasted picture's file is in a folder emptied at quit: not worth remembering.
        self.init(name: attachment.name, path: DataVault.isTemporary(attachment.url) ? nil : attachment.url.path,
                  picture: attachment.isImage ? attachment.id : nil,
                  width: attachment.pixels.map { Int($0.width) }, height: attachment.pixels.map { Int($0.height) }, bytes: attachment.bytes)
    }
}

/// The pictures sent in chats, kept beside Chats.json and sealed the same way: a screenshot is often
/// moved or thrown away soon after, and an earlier chat should still show it and be able to go on
/// about it. Each goes when its chat does.
enum ChatPictures {
    /// (Tests point it at a temporary folder.)
    nonisolated(unsafe) static var folder = ChatStore.historyURL.deletingLastPathComponent().appendingPathComponent("ChatPictures", isDirectory: true)

    static func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".jpg") }

    /// Off the main thread, as all of these but `cached`.
    static func save(_ data: Data, as id: UUID) {
        let url = url(id)
        if !FileManager.default.fileExists(atPath: url.path) { DataVault.write(data, to: url) }
    }

    static func data(_ id: UUID) -> Data? { DataVault.read(url(id)) }

    /// Removes the pictures of chats that are gone. Only files this made (named by an id) are touched.
    static func prune(keeping used: Set<UUID>) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "jpg" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !used.contains(id) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Showing them

    /// Pixels on a preview's long side: the largest one shown, on a 2x screen.
    private static let previewSide = 560
    nonisolated(unsafe) private static let previews: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    static func cached(_ id: UUID) -> NSImage? { previews.object(forKey: id as NSUUID) }

    /// The picture made small for the chat, from its data or else the copy kept.
    @discardableResult
    static func preview(_ id: UUID, data: Data? = nil) -> NSImage? {
        if let image = cached(id) { return image }
        guard let data = data ?? Self.data(id), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: previewSide] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
        previews.setObject(image, forKey: id as NSUUID)
        return image
    }

    /// The size to show a picture at: whole, within `room`, never larger than it is. A sliver (a
    /// screenshot of one line, a long page) is cropped rather than shown too thin to see.
    static func fit(width: Int?, height: Int?, in room: CGSize) -> CGSize {
        guard let width, let height, width > 0, height > 0 else { return CGSize(width: room.height * 0.8, height: room.height * 0.8) }
        let w = CGFloat(width), h = CGFloat(height)
        let scale = min(room.width / w, room.height / h, 1)
        return CGSize(width: max((w * scale).rounded(), 56), height: max((h * scale).rounded(), 44))
    }

    /// A file to look at full size: the original, or an opened copy of the one kept.
    static func viewable(_ file: SentFile, data: Data?) -> URL? {
        if let original = file.original { return original }
        guard let id = file.picture else { return nil }
        let name = id.uuidString.prefix(8) + " " + (file.name as NSString).deletingPathExtension + ".jpg"
        if let data {
            let copy = DataVault.openedFolder.appendingPathComponent(name)
            return (try? data.write(to: copy, options: .atomic)) == nil ? nil : copy
        }
        return DataVault.openedCopy(of: url(id), named: name)
    }

    /// A kept file, ready to go to a model again: a picture's copy, or the file if it's still there.
    static func attachment(_ file: SentFile) -> ChatAttachment? {
        if let id = file.picture, let data = data(id) {
            var pixels: CGSize?
            if let w = file.width, let h = file.height { pixels = CGSize(width: w, height: h) }
            let made = ChatAttachment(name: file.name, url: file.path.map { URL(fileURLWithPath: $0) } ?? url(id), content: .image(data),
                                      trimmed: false, pixels: pixels, bytes: file.bytes)
            preview(made.id, data: data)
            return made
        }
        return file.original.flatMap { try? ChatAttachments.load($0) }
    }
}

/// What ⌘V or a drop brings to a chat besides words.
enum ChatPaste {
    /// The files copied, or a picture (a screenshot, an image from a page) put in a file; empty when
    /// it's words to type. A spreadsheet's cells carry a picture of themselves too: words win.
    static func files(on board: NSPasteboard = .general) -> [URL] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return files }
        return picture(on: board).map { [$0] } ?? []
    }

    static func picture(on board: NSPasteboard = .general) -> URL? {
        if board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return nil }
        // An image copied in a browser can come with its address, which isn't what's meant.
        if let words = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty,
           words.contains(where: \.isWhitespace) || URL(string: words)?.scheme?.hasPrefix("http") != true { return nil }
        guard let type = board.availableType(from: [.png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff,
                                                    NSPasteboard.PasteboardType(UTType.heic.identifier)]),
              let data = board.data(forType: type) else { return nil }
        return file(for: data)
    }

    /// Picture data as a file, in the folder that's emptied at launch and quit.
    static func file(for data: Data) -> URL? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { return nil }
        // The clipboard's TIFFs are huge: as a PNG.
        let png = type == .tiff ? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) : nil
        let ext = png != nil ? "png" : type.preferredFilenameExtension ?? "png"
        let folder = DataVault.openedFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent("Pasted picture." + ext)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try (png ?? data).write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }
}
