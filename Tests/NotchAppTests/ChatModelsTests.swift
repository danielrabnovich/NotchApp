import AppKit
import CoreText
import Foundation
import Testing
@testable import NotchApp

/// The chat's model menu: one list of every usable model, each once, in a steady order.
@MainActor
struct ChatModelsTests {
    private func describe(_ m: ToolModel) -> String { m.encoded }

    @Test func localServerThenOllamaThenAppleThenPlanThenKeys() {
        var a = ChatModels.Available()
        a.apple = true
        a.ollama = ["qwen3.5:9b", "gemma3:4b"]
        a.claudeCode = true
        a.codex = true
        a.servers = [.init(provider: .anthropic, model: "claude-opus-5-5", local: false),
                     .init(provider: .custom, model: "gemma-4-12b-it", local: true)]
        let groups = ChatModels.groups(a, describe: describe)
        #expect(groups.map(\.title) == [ChatModels.onThisMac, ChatModels.onPlan, ChatModels.withKey])
        #expect(groups[0].choices.map(\.model) == [ToolModel(provider: .custom, model: "gemma-4-12b-it"),
                                                   ToolModel(provider: .local, model: "gemma3:4b"),
                                                   ToolModel(provider: .local, model: "qwen3.5:9b"),
                                                   ToolModel(provider: .apple)])
        // Claude Code by name (not "its default", which says nothing), then Codex.
        #expect(groups[1].choices.map(\.model.model) == ["fable", "opus", "sonnet", "haiku", ""])
        #expect(groups[1].choices.last?.model.provider == .codex)
        #expect(groups[2].choices.map(\.model) == [ToolModel(provider: .anthropic, model: "claude-opus-5-5")])
    }

    @Test func nothingTwiceAndEmptySectionsLeftOut() {
        var a = ChatModels.Available()
        a.ollama = ["llama3.2", "llama3.2", ""]
        let groups = ChatModels.groups(a, describe: describe)
        #expect(groups.count == 1)
        #expect(groups[0].choices.map(\.model.model) == ["llama3.2"])
        #expect(ChatModels.groups(ChatModels.Available(), describe: describe).isEmpty)
    }

    @Test func aRemoteServerIsNotOnThisMac() {
        var a = ChatModels.Available()
        a.servers = [.init(provider: .custom, model: "big", local: false)]
        let groups = ChatModels.groups(a, describe: describe)
        #expect(groups.map(\.title) == [ChatModels.withKey])
    }

    @Test func anEmptyModelNameMeansTheProvidersPick() {
        let cloud: (AIProvider) -> String = { $0 == .anthropic ? "claude-opus-5-5" : "sonnet" }
        #expect(ChatModels.resolved(ToolModel(provider: .local), ollamaModel: "qwen3.5:9b", cloudModel: cloud)
                == ToolModel(provider: .local, model: "qwen3.5:9b"))
        #expect(ChatModels.resolved(ToolModel(provider: .anthropic), ollamaModel: "x", cloudModel: cloud)
                == ToolModel(provider: .anthropic, model: "claude-opus-5-5"))
        #expect(ChatModels.resolved(ToolModel(provider: .apple), ollamaModel: "x", cloudModel: cloud) == ToolModel(provider: .apple))
        #expect(ChatModels.resolved(ToolModel(provider: .local, model: "gemma3:4b"), ollamaModel: "x", cloudModel: cloud)
                == ToolModel(provider: .local, model: "gemma3:4b"))
    }

    @Test func aChatsPickWinsButRecallStaysOnThisMac() async {
        let s = AppSettings.shared
        let cloud = ToolModel(provider: .anthropic, model: "claude-opus-5-5")
        AITool.$pinned.withValue(cloud) {
            #expect(s.route(for: .search) == cloud)
            #expect(s.route(for: .recall) != cloud)
        }
        let local = ToolModel(provider: .local, model: "gemma3:4b")
        AITool.$pinned.withValue(local) { #expect(s.route(for: .recall) == local) }
        // Nothing is stored: outside the chat's work, Search is as Settings has it.
        #expect(AITool.pinned == nil)
    }

    @Test func theStreamedCallIsWhatAnswered() {
        let usage = ModelUsage()
        #expect(usage.answered == nil)
        usage.note(ToolModel(provider: .local, model: "router"), streamed: false)
        #expect(usage.answered == ToolModel(provider: .local, model: "router"))
        usage.note(ToolModel(provider: .claudeCode, model: "sonnet"), streamed: true)
        usage.note(ToolModel(provider: .local, model: "router"), streamed: false)
        #expect(usage.answered == ToolModel(provider: .claudeCode, model: "sonnet"))
    }
}

/// Files added to a chat: read plainly, capped, and packed for the model.
struct ChatAttachmentTests {
    private let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ChatAttachmentTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private func file(_ name: String, _ data: Data) -> URL {
        let url = folder.appendingPathComponent(name)
        try? data.write(to: url)
        return url
    }

    private func text(_ name: String, _ words: String) -> ChatAttachment {
        ChatAttachment(name: name, url: folder.appendingPathComponent(name), content: .text(words), trimmed: false)
    }

    private func image(_ name: String) -> ChatAttachment {
        ChatAttachment(name: name, url: folder.appendingPathComponent(name), content: .image(Data([0xFF, 0xD8])), trimmed: false)
    }

    @Test func readsTextAndCode() throws {
        let notes = try ChatAttachments.load(file("notes.md", Data("# Plan\nShip it.\n".utf8)))
        #expect(notes.content == .text("# Plan\nShip it."))
        #expect(!notes.trimmed)
        // A file with no extension still reads when it's text.
        let make = try ChatAttachments.load(file("Makefile", Data("all:\n\tswift build\n".utf8)))
        #expect(make.content == .text("all:\n\tswift build"))
    }

    @Test func longTextIsTrimmedAndSaysSo() throws {
        let long = String(repeating: "a", count: ChatAttachments.textLimit + 500)
        let a = try ChatAttachments.load(file("log.txt", Data(long.utf8)))
        #expect(a.trimmed)
        if case .text(let words) = a.content { #expect(words.count == ChatAttachments.textLimit) } else { Issue.record("not text") }
    }

    @Test func binaryFilesFoldersAndEmptyFilesAreRefusedPlainly() throws {
        var zip = Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00])
        zip.append(Data(repeating: 1, count: 100))
        #expect(throws: ChatAttachments.LoadError.unsupported(name: "archive.bin")) { try ChatAttachments.load(file("archive.bin", zip)) }
        #expect(throws: ChatAttachments.LoadError.folder(name: folder.lastPathComponent)) { try ChatAttachments.load(folder) }
        #expect(throws: ChatAttachments.LoadError.empty(name: "blank.txt")) { try ChatAttachments.load(file("blank.txt", Data(" \n".utf8))) }
        #expect(ChatAttachments.LoadError.unsupported(name: "x.zip").localizedDescription.contains("Text, code, PDFs and pictures"))
    }

    @Test func tooBigSaysHowBig() throws {
        let url = folder.appendingPathComponent("huge.txt")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ChatAttachments.maxTextBytes + 1))
        try handle.close()
        do {
            _ = try ChatAttachments.load(url)
            Issue.record("loaded a file over the limit")
        } catch let error as ChatAttachments.LoadError {
            guard case .tooBig(let name, _, _) = error else { Issue.record("wrong error \(error)"); return }
            #expect(name == "huge.txt")
            #expect(error.localizedDescription.contains("too big"))
        }
    }

    @Test func picturesAreMadeSmall() throws {
        let side = 3000
        let ctx = CGContext(data: nil, width: side, height: side / 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side / 2))
        let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        let a = try ChatAttachments.load(file("shot.png", png))
        guard case .image(let jpeg) = a.content, let rep = NSBitmapImageRep(data: jpeg) else { Issue.record("not a picture"); return }
        #expect(max(rep.pixelsWide, rep.pixelsHigh) == ChatAttachments.imageSide)
    }

    @Test func pdfsGiveTheirText() throws {
        let url = folder.appendingPathComponent("paper.pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let pdf = CGContext(url as CFURL, mediaBox: &box, nil)!
        pdf.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Quarterly results", attributes: [.font: NSFont.systemFont(ofSize: 14)]))
        pdf.textPosition = CGPoint(x: 20, y: 100)
        CTLineDraw(line, pdf)
        pdf.endPDFPage()
        pdf.closePDF()
        let a = try ChatAttachments.load(url)
        guard case .text(let words) = a.content else { Issue.record("no text"); return }
        #expect(words.contains("Quarterly results"))
    }

    @Test func longNamesShortenInTheMiddle() {
        #expect(ChatAttachments.shortName("list.txt") == "list.txt")
        let short = ChatAttachments.shortName("CleanShot 2026-11-03 at 18.16.15@2x.png")
        #expect(short.count <= 22)
        #expect(short.hasPrefix("CleanShot"))
        #expect(short.hasSuffix("2x.png"))
        #expect(short.contains("…"))
    }

    @Test func packingKeepsToTheRoomForWords() {
        let half = String(repeating: "q", count: ChatAttachments.totalTextLimit / 2 + 10)
        let packed = ChatAttachments.pack([text("a.txt", half), text("b.txt", half), text("c.txt", "left out")], canSee: true)
        #expect(packed.text.contains("<file name=\"a.txt\">"))
        // The second file fills the rest of the room, and says it's only the start.
        #expect(packed.text.contains("<file name=\"b.txt\" note=\"only the start of the file\">"))
        #expect(packed.droppedText == ["c.txt"])
        #expect(packed.text.filter { $0 == "q" }.count == ChatAttachments.totalTextLimit)
    }

    @Test func picturesOnlyGoToModelsThatSee() {
        let files = [text("a.txt", "hello"), image("one.png"), image("two.png")]
        let blind = ChatAttachments.pack(files, canSee: false)
        #expect(blind.images.isEmpty)
        #expect(blind.skippedImages == ["one.png", "two.png"])
        let seeing = ChatAttachments.pack(files, canSee: true)
        #expect(seeing.images.count == 2)
        #expect(seeing.skippedImages.isEmpty)
        let many = ChatAttachments.pack((0..<6).map { image("\($0).png") }, canSee: true)
        #expect(many.images.count == ChatAttachments.maxImages)
        #expect(many.skippedImages == ["4.png", "5.png"])
    }

    @Test func theMessageCarriesTheQuestionThenTheFiles() {
        let packed = ChatAttachments.pack([text("notes.md", "Ship it."), image("p.png")], canSee: true)
        let message = ChatAttachments.message("What's the plan?", packed)
        #expect(message.hasPrefix("What's the plan?\n\nFiles the user attached:\n<file name=\"notes.md\">\nShip it.\n</file>"))
        #expect(message.hasSuffix("(The user attached a picture, shown with this message.)"))
        #expect(ChatAttachments.message("Hi", ChatAttachments.Packed()) == "Hi")
        // A model that can't see is told the picture is there, so it doesn't go looking for it.
        let blind = ChatAttachments.message("What's this?", ChatAttachments.pack([image("p.png")], canSee: false))
        #expect(blind.contains("“p.png”, which you can't see"))
    }
}
