import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// What answered: the model calls made inside some work (`AITool.$usage`) note the model each one
/// ran on, so a chat reply can say which model wrote it. The streamed call is the one that wrote
/// the words; quick structured calls (routing, ranking) count only when nothing streamed.
final class ModelUsage: @unchecked Sendable {
    private let lock = NSLock()
    private var streamed: ToolModel?
    private var any: ToolModel?

    func note(_ model: ToolModel, streamed: Bool) {
        lock.withLock {
            if streamed { self.streamed = model }
            any = model
        }
    }

    /// The reply isn't the whole of it: the model hit its length limit, the connection ended early, or it was
    /// only given part of the text. Never to be put in place of what somebody wrote.
    private var short = false
    func noteCutShort() { lock.withLock { short = true } }
    var cutShort: Bool { lock.withLock { short } }

    var answered: ToolModel? { lock.withLock { streamed ?? any } }
}

/// The model that wrote a reply, as the chat labels it, kept with the conversation.
struct Answerer: Codable, Equatable, Hashable {
    /// "Unsloth · gemma-4-12b-it", "Claude Code · Sonnet".
    let name: String
    /// The provider's raw value, for the colour of where it went.
    let provider: String
    /// Ran on this Mac (Apple, Ollama, or a server at a local address such as Unsloth's).
    let local: Bool

    @MainActor init(_ route: ToolModel) {
        let s = AppSettings.shared
        name = AppSettings.describe(route, settings: s)
        provider = route.provider.rawValue
        local = s.runsOnThisMac(route.provider)
    }

    var aiProvider: AIProvider? { AIProvider(rawValue: provider) }
}

/// Every model a chat can switch to, in one list: what runs on this Mac, what runs on a plan, and
/// what runs with a key. Built from what Settings › Models already has set up; nothing new is kept.
enum ChatModels {
    struct Choice: Identifiable, Hashable {
        let model: ToolModel
        let title: String
        var id: String { model.encoded }
    }

    struct Group: Identifiable, Hashable {
        let title: String
        let choices: [Choice]
        var id: String { title }
    }

    /// A server set up in Settings › Models (a key or none needed, and a model).
    struct Server: Hashable {
        let provider: AIProvider
        let model: String
        /// At a local address (Unsloth's llama.cpp): listed with the models on this Mac.
        let local: Bool
    }

    /// What's usable right now.
    struct Available {
        var apple = false
        /// Ollama's installed tags.
        var ollama: [String] = []
        var claudeCode = false
        var codex = false
        var servers: [Server] = []
    }

    static let onThisMac = "On this Mac"
    static let onPlan = "On your plan"
    static let withKey = "With your key"

    /// The menu's sections, in order, empty ones left out. A local server (Unsloth) comes first,
    /// then Ollama's models, then Apple's; Claude Code's models by name, then Codex; then the keyed
    /// providers, each with the model picked for it in Settings. Nothing is listed twice.
    static func groups(_ a: Available, describe: (ToolModel) -> String) -> [Group] {
        var seen = Set<ToolModel>()
        func choices(_ models: [ToolModel]) -> [Choice] {
            models.compactMap { model in
                guard seen.insert(model).inserted else { return nil }
                return Choice(model: model, title: describe(model))
            }
        }
        let local = choices(
            a.servers.filter(\.local).map { ToolModel(provider: $0.provider, model: $0.model) }
            + a.ollama.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ToolModel(provider: .local, model: $0) }
            + (a.apple ? [ToolModel(provider: .apple)] : []))
        let plan = choices(
            (a.claudeCode ? CLIAgent.Tool.claude.suggestedModels.filter { !$0.id.isEmpty }.map { ToolModel(provider: .claudeCode, model: $0.id) } : [])
            + (a.codex ? [ToolModel(provider: .codex)] : []))
        let keyed = choices(a.servers.filter { !$0.local }.map { ToolModel(provider: $0.provider, model: $0.model) })
        return [Group(title: onThisMac, choices: local), Group(title: onPlan, choices: plan), Group(title: withKey, choices: keyed)]
            .filter { !$0.choices.isEmpty }
    }

    /// The same model however it's written: an empty model name means the one picked for that
    /// provider in Settings, so "Ollama" and "Ollama · qwen3.5:9b" can be one choice.
    static func resolved(_ route: ToolModel, ollamaModel: String, cloudModel: (AIProvider) -> String) -> ToolModel {
        guard route.model.isEmpty, route.provider != .apple, route.provider != .codex else { return route }
        return ToolModel(provider: route.provider, model: route.provider == .local ? ollamaModel : cloudModel(route.provider))
    }
}

extension AppSettings {
    func resolved(_ route: ToolModel) -> ToolModel {
        ChatModels.resolved(route, ollamaModel: ollamaModel, cloudModel: cloudModel(for:))
    }
}

// MARK: - Attachments

/// A file added to a chat: its words (text, code, a PDF's text) or a picture, read once when it's
/// added, and sent with the next message.
struct ChatAttachment: Identifiable, Equatable {
    enum Content: Equatable {
        case text(String)
        /// A JPEG, already made small enough for a model.
        case image(Data)
    }

    let id = UUID()
    let name: String
    let url: URL
    let content: Content
    /// Longer than one file may send: only the start goes.
    let trimmed: Bool
    /// A picture's size, as it's sent.
    var pixels: CGSize? = nil
    /// The file's size on disk.
    var bytes: Int64? = nil

    var isImage: Bool { if case .image = content { true } else { false } }
}

enum ChatAttachments {
    /// Words from one file, at most (about 6,000 tokens).
    static let textLimit = 24_000
    /// Words from all of one message's files together, so a local model's context still has room
    /// for the conversation and the reply.
    static let totalTextLimit = 40_000
    /// The largest files read at all.
    static let maxTextBytes = 10_000_000
    static let maxPDFBytes = 50_000_000
    static let maxImageBytes = 30_000_000
    static let maxImages = 4
    static let maxFiles = 8
    /// Pictures are made this many pixels on the long side at most.
    static let imageSide = 1568

    enum LoadError: LocalizedError, Equatable {
        case tooBig(name: String, size: Int64, limit: Int)
        case unsupported(name: String)
        case folder(name: String)
        case unreadable(name: String)
        case empty(name: String)

        var errorDescription: String? {
            switch self {
            case .tooBig(let name, let size, let limit):
                "“\(name)” is too big to add (\(bytes(size))). Files up to \(bytes(Int64(limit))) can go in a chat."
            case .unsupported(let name):
                "“\(name)” can't be read here. Text, code, PDFs and pictures can be added."
            case .folder(let name):
                "“\(name)” is a folder. Add the files in it instead."
            case .unreadable(let name):
                "Couldn't read “\(name)”."
            case .empty(let name):
                "“\(name)” has no text to read."
            }
        }

        private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    }

    /// Reads a file for a chat. Slow for a big PDF or picture: call it off the main thread.
    static func load(_ url: URL) throws -> ChatAttachment {
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
        if values?.isDirectory == true { throw LoadError.folder(name: name) }
        let size = Int64(values?.fileSize ?? 0)
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)

        if let type, type.conforms(to: .pdf) {
            guard size <= maxPDFBytes else { throw LoadError.tooBig(name: name, size: size, limit: maxPDFBytes) }
            guard let document = PDFDocument(url: url) else { throw LoadError.unreadable(name: name) }
            return try text(document.string ?? "", name: name, url: url, bytes: size)
        }
        if let type, type.conforms(to: .image) {
            guard size <= maxImageBytes else { throw LoadError.tooBig(name: name, size: size, limit: maxImageBytes) }
            guard let (jpeg, pixels) = smallJPEG(url) else { throw LoadError.unreadable(name: name) }
            let picture = ChatAttachment(name: name, url: url, content: .image(jpeg), trimmed: false, pixels: pixels, bytes: size)
            // Ready to show the moment it's added.
            ChatPictures.preview(picture.id, data: jpeg)
            return picture
        }
        let known = type.map { t in [UTType.text, .sourceCode, .json, .xml, .propertyList, .script, .commaSeparatedText].contains { t.conforms(to: $0) } } ?? false
        guard size <= maxTextBytes else {
            throw known ? LoadError.tooBig(name: name, size: size, limit: maxTextBytes) : LoadError.unsupported(name: name)
        }
        guard let data = try? Data(contentsOf: url) else { throw LoadError.unreadable(name: name) }
        guard let string = decodeText(data) else { throw LoadError.unsupported(name: name) }
        return try text(string, name: name, url: url, bytes: size)
    }

    private static func text(_ string: String, name: String, url: URL, bytes: Int64) throws -> ChatAttachment {
        let clean = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw LoadError.empty(name: name) }
        let trimmed = clean.count > textLimit
        return ChatAttachment(name: name, url: url, content: .text(trimmed ? String(clean.prefix(textLimit)) : clean), trimmed: trimmed, bytes: bytes)
    }

    /// Files whose whole path is in a message, and the message without them. Dropping or pasting a file
    /// into the text field types its path there; what's meant is the file. Only kinds a chat can read
    /// count, and a path on its own stays as the message.
    static func paths(in message: String) -> (text: String, files: [URL]) {
        var rest = message[...]
        var text = "", files: [URL] = []
        while let slash = rest.firstIndex(of: "/") {
            let startsWord = slash == rest.startIndex ? (text.last?.isWhitespace ?? true) : rest[rest.index(before: slash)].isWhitespace
            if startsWord, let end = pathEnd(rest[slash...]) {
                text += rest[..<slash]
                files.append(URL(fileURLWithPath: String(rest[slash..<end])))
                rest = rest[end...]
            } else {
                let next = rest.index(after: slash)
                text += rest[..<next]
                rest = rest[next...]
            }
        }
        guard !files.isEmpty else { return (message, []) }
        text = (text + rest).replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text.isEmpty ? message : text, files)
    }

    /// Where the longest path to a readable file ends (names have spaces, so each word is tried).
    private static func pathEnd(_ s: Substring) -> String.Index? {
        let line = s.prefix { !$0.isNewline }.prefix(1024)
        var end = line.endIndex
        while end > line.startIndex {
            let path = String(line[..<end])
            var folder: ObjCBool = false
            if let type = UTType(filenameExtension: (path as NSString).pathExtension),
               [UTType.image, .pdf, .text, .json, .xml].contains(where: type.conforms(to:)),
               FileManager.default.fileExists(atPath: path, isDirectory: &folder), !folder.boolValue { return end }
            guard let space = line[..<end].lastIndex(where: \.isWhitespace) else { return nil }
            end = space
        }
        return nil
    }

    /// Text if it reads as text: UTF-8 (or Latin-1 for older files) with no NUL bytes near the start,
    /// which only binary files have.
    static func decodeText(_ data: Data) -> String? {
        if data.prefix(8192).contains(0) { return nil }
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(data: data, encoding: .isoLatin1)
    }

    private static func smallJPEG(_ url: URL) -> (Data, CGSize)? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: imageSide]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? (data as Data, CGSize(width: image.width, height: image.height)) : nil
    }

    /// A long file name shortened in the middle, keeping its start and its extension, for a chip.
    static func shortName(_ name: String, limit: Int = 22) -> String {
        guard name.count > limit else { return name }
        let ext = (name as NSString).pathExtension
        let tail = ext.isEmpty || ext.count > 6 ? String(name.suffix(6)) : String(name.suffix(min(ext.count + 4, 10)))
        return String(name.prefix(max(limit - tail.count - 1, 4))) + "…" + tail
    }

    /// One message's files, ready for the model.
    struct Packed: Equatable {
        /// The files' words, each set apart with its name, to go after the message.
        var text = ""
        var images: [Data] = []
        /// Pictures left out: the model can't see, or there were more than it takes.
        var skippedImages: [String] = []
        /// Files left out because the others used up the room for words.
        var droppedText: [String] = []
    }

    /// Packs the files: the words of each in turn while there's room, the pictures if the model can
    /// see them.
    static func pack(_ attachments: [ChatAttachment], canSee: Bool) -> Packed {
        var packed = Packed()
        var room = totalTextLimit
        var blocks: [String] = []
        for attachment in attachments {
            switch attachment.content {
            case .text(let words):
                guard room > 0 else { packed.droppedText.append(attachment.name); continue }
                let part = String(words.prefix(room))
                room -= part.count
                let cut = attachment.trimmed || part.count < words.count
                blocks.append("<file name=\"\(attachment.name)\"\(cut ? " note=\"only the start of the file\"" : "")>\n\(part)\n</file>")
            case .image(let data):
                if canSee, packed.images.count < maxImages { packed.images.append(data) } else { packed.skippedImages.append(attachment.name) }
            }
        }
        packed.text = blocks.joined(separator: "\n\n")
        return packed
    }

    /// The message as the model gets it: what was asked, then the files.
    static func message(_ question: String, _ packed: Packed) -> String {
        var parts = [question]
        if !packed.text.isEmpty { parts.append("Files the user attached:\n\(packed.text)") }
        if !packed.images.isEmpty { parts.append("(The user attached \(packed.images.count == 1 ? "a picture" : "\(packed.images.count) pictures"), shown with this message.)") }
        // Said, so a model that can't see doesn't go looking for them: it says it can't.
        if !packed.skippedImages.isEmpty {
            let names = packed.skippedImages.map { "“\($0)”" }.joined(separator: ", ")
            parts.append("(The user also attached \(names), which you can't see. If they ask about it, say you can't see pictures and that a model that can see would help.)")
        }
        return parts.joined(separator: "\n\n")
    }
}
