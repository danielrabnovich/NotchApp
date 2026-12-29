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

    @Test func recallsDefaultIsAModelThatIsHere() {
        #expect(AppSettings.onDeviceDefault(ollama: true, server: .custom, apple: true).provider == .local)
        #expect(AppSettings.onDeviceDefault(ollama: false, server: .custom, apple: true).provider == .custom)
        #expect(AppSettings.onDeviceDefault(ollama: false, server: nil, apple: true).provider == .apple)
        #expect(AppSettings.onDeviceDefault(ollama: false, server: nil, apple: false).provider == .local)
        // Whatever the default, Recall's is on this Mac.
        let s = AppSettings.shared
        #expect(s.runsOnThisMac(s.defaultRoute(for: .recall).provider))
    }

    @Test func anotherMacOnTheNetworkIsNotThisOne() {
        #expect(CloudLLM.isThisMac(URL(string: "http://127.0.0.1:8091/v1")!))
        #expect(!CloudLLM.isThisMac(URL(string: "http://studio.local:8091/v1")!))
        #expect(CloudLLM.isLocal(URL(string: "http://studio.local:8091/v1")!))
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

/// What a chat's follow-ups see: files whose path was typed, pictures sent before, a window that changed.
@MainActor
struct ChatContextTests {
    private func file(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat context \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    private func screen(_ text: String, title: String) -> ScreenContext {
        ScreenContext(image: nil, appName: "Safari", bundleID: nil, windowTitle: title, location: nil, selection: nil,
                      text: text, textSource: .accessibility)
    }

    @Test func aDroppedPathIsTheFile() throws {
        let url = try file("CleanShot 2026-12-25 at 21.33.29.png")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let before = ChatAttachments.paths(in: "\(url.path) This should be no right")
        #expect(before.text == "This should be no right")
        #expect(before.files.map(\.path) == [url.path])
        let after = ChatAttachments.paths(in: "and/or this one \(url.path)")
        #expect(after.text == "and/or this one")
        #expect(after.files.map(\.path) == [url.path])
        // Two at once, and one with nothing said.
        #expect(ChatAttachments.paths(in: "\(url.path) \(url.path)").files.count == 2)
        let alone = ChatAttachments.paths(in: url.path)
        #expect(alone.text == url.path && alone.files.count == 1)
    }

    @Test func otherSlashesStayWords() {
        for text in ["yes/no", "/Users is a folder", "see https://example.com/a.png", "/nowhere/at all.png", "/"] {
            let found = ChatAttachments.paths(in: text)
            #expect(found.text == text && found.files.isEmpty)
        }
    }

    @Test func theLastPicturesCarryOn() {
        func message(_ names: String...) -> ChatStore.Message {
            var m = ChatStore.Message(role: .user, text: "q")
            m.attachments = names.map { .init(name: $0, url: URL(fileURLWithPath: "/" + $0), content: .image(Data()), trimmed: false) }
            return m
        }
        #expect(ChatStore.lastPictures([message("a.png"), message("b.png", "c.png"), message()]).map(\.name) == ["b.png", "c.png"])
        #expect(ChatStore.lastPictures([message()]).isEmpty)
    }

    @Test func aChangedWindowIsToldApart() {
        let first = screen("Card number", title: "Page 2"), next = screen("Which branch do you use?", title: "Page 3")
        let changed = ScreenQuestion.prompt("No, right?", context: next, before: first)
        #expect(changed.contains("When the conversation started"))
        #expect(changed.contains("Card number"))
        #expect(changed.hasSuffix("Which branch do you use?"))
        #expect(!ScreenQuestion.prompt("q", context: first, before: first).contains("When the conversation started"))
    }

    @Test func attachedPicturesAreToldFromTheWindow() {
        #expect(ScreenQuestion.pictureNote(window: true, attached: 0) == " (the image)")
        #expect(ScreenQuestion.pictureNote(window: true, attached: 1).contains("the first image; the other one is a picture"))
        #expect(ScreenQuestion.pictureNote(window: false, attached: 2).contains("the images are pictures"))
    }

    // MARK: The list of chats

    private func answered(_ change: (inout AssistantStore.Job) -> Void = { _ in }) -> AssistantStore.Job {
        var job = AssistantStore.Job(query: "red panda diet", route: .web)
        job.typed = "red panda diet"
        job.answer = "Bamboo."
        job.state = .done
        change(&job)
        return job
    }

    @Test func answersInWordsAreKeptAndResultsAreNot() {
        #expect(ChatStore.keeps(answered()))
        #expect(ChatStore.keeps(answered { $0.route = .screen }))
        #expect(!ChatStore.keeps(answered { $0.answer = nil }))
        #expect(!ChatStore.keeps(answered { $0.typed = nil }))
        #expect(!ChatStore.keeps(answered { $0.state = .failed("no") }))
        #expect(!ChatStore.keeps(answered { $0.ranTitle = "Timer" }))
        #expect(!ChatStore.keeps(answered { $0.fromPhone = true }))
    }

    @Test func titlesStayOnOneLine() {
        #expect(ChatStore.oneLine("what goes\n\n  here?\t ok") == "what goes here? ok")
        #expect(ChatStore.titleLine("/Users/me/My Files/Shot 1.png Is this no?") == "Shot 1.png Is this no?")
        #expect(ChatStore.titleLine("yes/no at https://example.com/a/b") == "yes/no at https://example.com/a/b")
        #expect(ChatStore.Saved(id: UUID(), title: " \n", updated: Date(), lines: []).name == "Untitled")
    }

    @Test func chatsAreGroupedByDay() {
        let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let chats = [0.0, 0, 1, 3, 20, 90].map {
            ChatStore.Saved(id: UUID(), title: "t", updated: now.addingTimeInterval(-$0 * 86_400), lines: [])
        }
        let days = ChatStore.days(chats.reversed(), now: now)
        #expect(days.map(\.title) == ["Today", "Yesterday", "Previous 7 Days", "Previous 30 Days", "Older"])
        #expect(days.map(\.chats.count) == [2, 1, 1, 1, 1])
    }
}

/// These write chats: only in a throwaway home (see `ScreenRenders`).
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil)) struct ChatListTests {
    @Test func editingCanBeGivenUp() {
        let store = ChatStore.shared
        store.clearHistory()
        store.open(.init(id: UUID(), title: "one", updated: Date(), lines: (0..<4).map { .init(user: $0 % 2 == 0, text: "line \($0)") }))
        store.edit(store.messages[2])
        #expect(store.editing == store.messages[2].id)
        store.cancelEdit()
        #expect(store.editing == nil && store.messages.count == 4)
        // A reply isn't yours to edit.
        store.edit(store.messages[1])
        #expect(store.editing == nil)
        store.newChat()
    }

    @Test func followingUpGoesOnInTheSameChat() {
        let store = ChatStore.shared
        store.clearHistory()
        store.newChat()
        var job = AssistantStore.Job(query: "red panda diet", route: .web)
        job.typed = "red panda diet"; job.answer = "Bamboo."; job.state = .done
        store.keepAnswer(job)
        store.keepAnswer(job)
        #expect(store.history.map(\.id) == [job.id])
        store.start(from: job)
        #expect(store.history.map(\.id) == [job.id])
        #expect(store.messages.count == 2)
        // Asked again after being carried on: a chat of its own.
        var again = AssistantStore.Job(query: "red panda diet", route: .web)
        again.typed = job.typed; again.answer = "Mostly bamboo."; again.state = .done
        store.keepAnswer(again)
        #expect(store.history.map(\.id) == [again.id, job.id])
        // Followed up from Search once more, after going further: nothing said since is lost.
        store.newChat()
        store.record(job.id, title: job.query, lines: (0..<4).map { .init(user: $0 % 2 == 0, text: "line \($0)") }, kind: ChatStore.Saved.search)
        store.start(from: job)
        #expect(store.messages.count == 4)
        store.clearHistory()
        store.newChat()
    }
}

/// Pictures in chats: kept with them, shown again, pasted, and gone when their chat is.
@MainActor
@Suite(.serialized) struct ChatPicturesTests {
    private func png(_ width: Int, _ height: Int) throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    private func inTemporaryFolder(_ work: (URL) async throws -> Void) async throws {
        let before = ChatPictures.folder
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat pictures \(UUID().uuidString)")
        ChatPictures.folder = folder
        defer { ChatPictures.folder = before; try? FileManager.default.removeItem(at: folder) }
        try await work(folder)
    }

    @Test func aPictureIsKeptSealedAndComesBack() async throws {
        try await inTemporaryFolder { folder in
            let shot = folder.appendingPathComponent("shot.png")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png(300, 120).write(to: shot)
            let attachment = try ChatAttachments.load(shot)
            #expect(attachment.pixels == CGSize(width: 300, height: 120))
            guard case .image(let jpeg) = attachment.content else { Issue.record("not a picture"); return }
            let (kept, back) = await Task.detached {
                ChatPictures.save(jpeg, as: attachment.id)
                return (try? Data(contentsOf: ChatPictures.url(attachment.id)), ChatPictures.attachment(SentFile(attachment)))
            }.value
            #expect(kept.map(DataVault.isSealed) == true)
            #expect(back?.content == attachment.content && back?.name == "shot.png" && back?.pixels == attachment.pixels)
        }
    }

    @Test func onlyPicturesOfChatsThatAreGoneAreRemoved() async throws {
        try await inTemporaryFolder { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let used = UUID(), gone = UUID()
            for name in [used.uuidString + ".jpg", gone.uuidString + ".jpg", "notes.jpg", gone.uuidString + ".txt"] {
                try Data("x".utf8).write(to: folder.appendingPathComponent(name))
            }
            ChatPictures.prune(keeping: [used])
            #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) == [used.uuidString + ".jpg", "notes.jpg", gone.uuidString + ".txt"])
        }
    }

    @Test func picturesFitWithoutGrowingOrVanishing() {
        let room = CGSize(width: 260, height: 220)
        #expect(ChatPictures.fit(width: 2600, height: 1300, in: room) == CGSize(width: 260, height: 130))
        #expect(ChatPictures.fit(width: 80, height: 60, in: room) == CGSize(width: 80, height: 60))
        #expect(ChatPictures.fit(width: 1500, height: 40, in: room).height == 44)
        #expect(ChatPictures.fit(width: 40, height: 1500, in: room).width == 56)
        #expect(ChatPictures.fit(width: nil, height: nil, in: room).width > 100)
    }

    @Test func chatsKeptBeforeStillRead() throws {
        let old = #"{"user":true,"text":"which one","sources":[],"files":["Shot 1.png"]}"#
        let line = try JSONDecoder().decode(ChatStore.Saved.Line.self, from: Data(old.utf8))
        #expect(line.sent == [SentFile(name: "Shot 1.png")])
        // And one kept now still has the names an older copy of the app reads.
        let new = ChatStore.Saved.Line(user: true, text: "", files: ["a.png"], attached: [SentFile(name: "a.png", picture: UUID())])
        #expect(new.said == "a.png")
        #expect(try JSONDecoder().decode(ChatStore.Saved.Line.self, from: JSONEncoder().encode(new)) == new)
    }

    @Test func pastingTakesPicturesAndFilesButLeavesWords() throws {
        let board = NSPasteboard(name: .init("NotchAppTests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let picture = try png(20, 10)
        board.clearContents()
        board.setData(picture, forType: .png)
        let pasted = try #require(ChatPaste.files(on: board).first)
        #expect(pasted.lastPathComponent == "Pasted picture.png")
        // Its file goes at quit, so where it was isn't kept.
        #expect(SentFile(try ChatAttachments.load(pasted)).path == nil)
        // An image copied from a page brings its address along; a spreadsheet's cells, their words.
        board.setString("https://example.com/a.png", forType: .string)
        #expect(ChatPaste.files(on: board).count == 1)
        board.setString("Total\t12", forType: .string)
        #expect(ChatPaste.files(on: board).isEmpty)
        board.clearContents()
        board.setString("just words", forType: .string)
        #expect(ChatPaste.files(on: board).isEmpty)
        board.clearContents()
        board.writeObjects([pasted as NSURL])
        #expect(ChatPaste.files(on: board).map(\.lastPathComponent) == ["Pasted picture.png"])
        #expect(ChatPaste.picture(on: board) == nil)
    }

    @Test func aPathTypedIsLiftedOutAndACommandKeepsIts() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lift \(UUID().uuidString).png")
        try png(4, 4).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(ChatStore.lift(url.path)?.words == "")
        #expect(ChatStore.lift("\(url.path) is this no?")?.words == "is this no?")
        #expect(ChatStore.lift("yes/no") == nil)
    }

    @Test func aFollowUpInTheAskCardKnowsWhatItFollows() {
        let first = AskSession.prompt(question: "Fix it", selection: "helo", appName: nil, around: nil)
        #expect(!first.contains("Earlier in this conversation"))
        let next = AskSession.prompt(question: "Shorter", selection: "helo", appName: nil, around: nil, past: [("Fix it", "Hello")])
        #expect(next.contains("User: Fix it\nYou: Hello") && next.hasSuffix("Request: Shorter"))
    }
}
