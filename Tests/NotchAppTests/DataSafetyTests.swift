import Foundation
import Network
import Testing
@testable import NotchApp

/// Tests that write where the stores write: only with a home of their own (CFFIXED_USER_HOME), or on CI.
private let ownHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil || ProcessInfo.processInfo.environment["CI"] == "true"

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchSafety-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// What was saved and can't be read is set aside, never written over.
@Suite struct SavedDataTests {
    private struct Thing: Codable, Equatable { let name: String; let count: Int }

    @Test func oneBadEntryDoesntTakeTheRest() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("things.json")
        let original = Data(#"[{"name":"a","count":1},{"name":"b","count":"many"},{"name":"c","count":3}]"#.utf8)
        try original.write(to: file)
        let loaded = SavedData.list(Thing.self, at: file, sealed: false, name: "Things")
        #expect(loaded.items == [Thing(name: "a", count: 1), Thing(name: "c", count: 3)])
        #expect(loaded.canSave && loaded.lost)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: folder.appendingPathComponent("things.json.unreadable")) == original)
        #expect(SavedData.hasSetAside(file))
    }

    @Test func aSecondDamagedFileDoesntReplaceTheFirst() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("things.json")
        for text in ["[{\"name\":", "not a list"] {
            try Data(text.utf8).write(to: file)
            let loaded = SavedData.list(Thing.self, at: file, sealed: false, name: "Things")
            #expect(loaded.items.isEmpty && loaded.canSave && loaded.lost)
        }
        #expect(try String(contentsOf: folder.appendingPathComponent("things.json.unreadable"), encoding: .utf8) == "[{\"name\":")
        #expect(try String(contentsOf: folder.appendingPathComponent("things.json.unreadable 2"), encoding: .utf8) == "not a list")
    }

    @Test func whatCantBeMovedIsntWrittenOver() throws {
        let folder = try temporaryFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("things.json")
        try Data("damaged".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(!SavedData.list(Thing.self, at: file, sealed: false, name: "Things").canSave)
    }

    @Test func nothingThereIsAFreshStart() throws {
        let loaded = SavedData.list(Thing.self, at: URL(fileURLWithPath: "/nowhere/things.json"), sealed: true, name: "Things")
        #expect(loaded.items.isEmpty && loaded.canSave && !loaded.lost)
    }

    @Test func aSealedFileOpensAndADamagedOneIsKept() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("things.json")
        try DataVault.seal(JSONEncoder().encode([Thing(name: "a", count: 1)])).write(to: file)
        #expect(SavedData.list(Thing.self, at: file, sealed: true, name: "Things").items.count == 1)
        var damaged = try Data(contentsOf: file)
        damaged[damaged.count - 1] ^= 0xFF
        try damaged.write(to: file)
        let loaded = SavedData.list(Thing.self, at: file, sealed: true, name: "Things")
        #expect(loaded.canSave && loaded.lost)
        #expect(try Data(contentsOf: folder.appendingPathComponent("things.json.unreadable")) == damaged)
    }

    @Test func settingsKeepWhatCouldntBeRead() throws {
        let name = "NotchSafety-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let data = Data(#"[{"name":"a","count":1},{"nome":"b"}]"#.utf8)
        defaults.set(data, forKey: "things")
        #expect(SavedData.list(Thing.self, in: defaults, key: "things", name: "Things")?.items.count == 1)
        #expect(defaults.data(forKey: "things.unreadable") == data)
        #expect(SavedData.list(Thing.self, in: defaults, key: "none", name: "Things") == nil)
    }

    @Test func aDamagedRecallHistoryIsSetAside() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("recall.sqlite")
        let junk = Data((0..<8192).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try junk.write(to: file)
        #expect(RecallStore(file: file).open(create: true))
        #expect(try Data(contentsOf: folder.appendingPathComponent("recall.sqlite.unreadable")) == junk)
        // And a good one is left as it is.
        #expect(RecallStore(file: file).open(create: true))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("recall.sqlite.unreadable 2").path))
    }
}

@MainActor @Suite(.serialized, .enabled(if: ownHome)) struct StoreSafetyTests {
    private var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchApp")
    }

    @Test func damagedTasksSurviveTheNextTask() throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let file = support.appendingPathComponent("tasks.json")
        var data = try JSONEncoder().encode((1...30).map { TaskItem(title: "Task \($0)") })
        data = data.prefix(data.count / 2)
        try data.write(to: file)
        TaskStore.shared.load()
        TaskStore.shared.add(title: "One more")
        #expect(try Data(contentsOf: file.appendingPathExtension("unreadable")) == data)
        #expect(TaskStore.shared.tasks.map(\.title) == ["One more"])
    }

    @Test func theShelfsOnlyCopiesGoToTheTrashLaterAndOnlyThose() throws {
        let shelf = ShelfStore.shared
        var trashed: [String] = []
        let real = shelf.moveToTrash
        shelf.moveToTrash = { trashed.append($0.lastPathComponent); return true }
        defer { shelf.moveToTrash = real }
        let kept = ShelfStore.keptFolder
        let own = kept.appendingPathComponent("photo.png"), stranger = kept.appendingPathComponent("not on the shelf.png")
        try Data("photo".utf8).write(to: own)
        try Data("other".utf8).write(to: stranger)
        shelf.add([own], pinned: true, copy: false)
        shelf.remove(try #require(shelf.items.first { $0.url.lastPathComponent == "photo.png" }))
        shelf.sweepLeaving()
        #expect(FileManager.default.fileExists(atPath: own.path) && trashed.isEmpty)
        shelf.sweepLeaving(now: Date().addingTimeInterval(ShelfStore.leavingTime + 1))
        #expect(trashed == ["photo.png"])
        #expect(FileManager.default.fileExists(atPath: stranger.path))

        // Put back before the hour's up: it stays.
        trashed = []
        shelf.add([own], pinned: true, copy: false)
        shelf.remove(try #require(shelf.items.first { $0.url.lastPathComponent == "photo.png" }))
        shelf.add([own], pinned: true, copy: false)
        shelf.sweepLeaving(now: Date().addingTimeInterval(ShelfStore.leavingTime + 1))
        #expect(trashed.isEmpty)
    }

    @Test func anUnreadableShelfListLosesNoFiles() throws {
        let shelf = ShelfStore.shared
        var trashed = 0
        let real = shelf.moveToTrash
        shelf.moveToTrash = { _ in trashed += 1; return true }
        defer { shelf.moveToTrash = real }
        let own = ShelfStore.keptFolder.appendingPathComponent("only copy.png")
        try Data("photo".utf8).write(to: own)
        UserDefaults.standard.set(Data("nonsense".utf8), forKey: "shelf.items")
        shelf.load()
        #expect(shelf.items.contains { $0.url.lastPathComponent == "only copy.png" && $0.pinned })
        shelf.sweepLeaving(now: Date().addingTimeInterval(86_400))
        #expect(trashed == 0)
    }

    @Test func resultsOfTheShelfsOwnCopiesGoToDownloads() throws {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        #expect(ShelfStore.resultFolder(for: ShelfStore.keptFolder.appendingPathComponent("a.png")) == downloads)
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(ShelfStore.resultFolder(for: folder.appendingPathComponent("a.png")).path == folder.standardizedFileURL.path)
    }
}

/// Text is only replaced by a whole result, over the text it was made from.
@Suite struct ReplaceSafetyTests {
    @Test func theSameSelectionOnlyDiffersInSpaces() {
        #expect(SelectionText.isSame("one two\nthree", "one  two\r\nthree "))
        #expect(!SelectionText.isSame("one two", "one two three"))
        #expect(!SelectionText.isSame("", ""))
    }

    /// Serves one canned reply to everything, then closes.
    private func reply(_ body: String, wire: AIProvider) async throws -> (text: String, short: Bool) {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
                connection.send(content: Data((head + body).utf8), isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let port: UInt16 = await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume(returning: listener.port!.rawValue) } }
            listener.start(queue: .global())
        }
        defer { listener.cancel() }
        let config = CloudLLM.Config(provider: wire, key: "none", model: "test", baseURL: URL(string: "http://127.0.0.1:\(port)/v1")!)
        let usage = ModelUsage()
        let text = try await AITool.$usage.withValue(usage) {
            try await CloudLLM.stream(config, system: "s", user: "u", images: []) { _ in }
        }
        return (text, usage.cutShort)
    }

    @Test(arguments: [("stop", true, false), ("length", true, true), (nil, false, true)] as [(String?, Bool, Bool)])
    func anOpenAIReplySaysWhenItsCutShort(reason: String?, done: Bool, short: Bool) async throws {
        var body = "data: {\"choices\":[{\"delta\":{\"content\":\"half an\"}}]}\n\n"
        if let reason { body += "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"\(reason)\"}]}\n\n" }
        if done { body += "data: [DONE]\n\n" }
        let got = try await reply(body, wire: .openai)
        #expect(got.text == "half an" && got.short == short)
    }

    @Test(arguments: [("end_turn", true, false), ("max_tokens", true, true), (nil, false, true)] as [(String?, Bool, Bool)])
    func aClaudeReplySaysWhenItsCutShort(reason: String?, done: Bool, short: Bool) async throws {
        var body = "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"half an\"}}\n\n"
        if let reason { body += "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"\(reason)\"}}\n\n" }
        if done { body += "data: {\"type\":\"message_stop\"}\n\n" }
        let got = try await reply(body, wire: .anthropic)
        #expect(got.text == "half an" && got.short == short)
    }
}

@Suite struct CleaningSafetyTests {
    @Test(arguments: ["Pictures/Photos Library.photoslibrary/originals/A/clip.mov", "VMs/Linux.utm/Data/disk.qcow2",
                      "Movies/Film.fcpbundle/Media/a.mov", "Parallels/Windows.pvm/disk.hds", "Old.app/Contents/big.bin"])
    func filesInsidePackagesArentLoose(path: String) {
        #expect(Cleaner.isInsidePackage(URL(fileURLWithPath: "/Users/someone/" + path)))
    }

    @Test(arguments: ["Movies/holiday.mov", "Projects/site.com/video.mp4", "Downloads/Photos Library.photoslibrary.zip"])
    func looseFilesAre(path: String) {
        #expect(!Cleaner.isInsidePackage(URL(fileURLWithPath: "/Users/someone/" + path)))
    }

    private func isLeftover(_ file: String, _ location: String, _ name: String, _ id: String, others: [(String, String)] = []) -> Bool {
        AppUninstaller.isLeftover(file, in: location, appName: name, bundleID: id,
                                  others: others.map { .init(url: URL(fileURLWithPath: "/Applications/\($0.0).app"), name: $0.0, bundleID: $0.1) })
    }

    @Test func anAppsFilesDontIncludeItsSiblings() {
        let chrome = ("Google Chrome", "com.google.Chrome")
        #expect(isLeftover("com.google.Chrome.plist", "Preferences", chrome.0, chrome.1))
        #expect(!isLeftover("com.google.Chrome.canary.plist", "Preferences", chrome.0, chrome.1))
        #expect(!isLeftover("com.google.Chrome.beta", "Caches", chrome.0, chrome.1))
        #expect(isLeftover("com.google.Chrome.canary.plist", "Preferences", "Google Chrome Canary", "com.google.Chrome.canary"))
        // One that's installed keeps its own, whatever it's called.
        #expect(!isLeftover("com.acme.editor.pro.plist", "Preferences", "Editor", "com.acme.editor", others: [("Editor Pro", "com.acme.editor.pro")]))
        #expect(isLeftover("com.acme.editor.helper.plist", "Preferences", "Editor", "com.acme.editor", others: [("Editor Pro", "com.acme.editor.pro")]))
        #expect(!isLeftover("com.other.vendor.app.plist", "Preferences", "App", "app"))
        #expect(!isLeftover("com.other.com.acme.editor", "Preferences", "Editor", "com.acme.editor"))
        #expect(isLeftover("group.com.acme.editor", "Group Containers", "Editor", "com.acme.editor"))
    }

    @Test func aMakersFolderIsntOneApps() {
        #expect(!isLeftover("Google", "Application Support", "Google", "com.google.GoogleApp"))
        #expect(isLeftover("Slack", "Application Support", "Slack", "com.tinyspeck.slackmacgap"))
        #expect(!isLeftover("Notes", "Application Support", "Notes", "com.acme.notes", others: [("Notes", "com.other.notes")]))
    }
}

@Suite struct RepeatingEventTests {
    @Test func theDayShownIsTheOneFound() {
        let first = Date(timeIntervalSince1970: 1_000_000)
        let days = (0..<5).map { (id: Optional("standup"), start: Optional(first.addingTimeInterval(Double($0) * 86_400))) }
        #expect(CalendarManager.occurrence(of: "standup", at: first.addingTimeInterval(3 * 86_400), among: days) == 3)
        // Not there any more: nothing, rather than the nearest or the first.
        #expect(CalendarManager.occurrence(of: "standup", at: first.addingTimeInterval(3 * 86_400 + 600), among: days) == nil)
        #expect(CalendarManager.occurrence(of: "lunch", at: first, among: days) == nil)
    }
}

/// Input that used to stop the app.
@Suite struct CrashTests {
    @Test func aCLIThatQuitsBeforeReadingIsAnError() async {
        let config = CLIAgent.Config(tool: .claude, executable: "/usr/bin/false", model: "", environment: [:])
        await #expect(throws: (any Error).self) {
            try await CLIAgent.stream(config, system: "s", user: "hi", images: [Data(count: 300_000)]) { _ in }
        }
    }

    @Test func hugeNumbersArentDurations() {
        #expect(CommandParser.minutes(in: "99999999999999999999") == nil)
        #expect(CommandParser.minutes(in: String(repeating: "9", count: 400)) == nil)
        #expect(CommandParser.minutes(in: "1h30") == 90)
        #expect(CommandHandler.duration(1e300).hasSuffix("m"))
        #expect(CommandHandler.duration(-5) == "0s")
        #expect(CommandHandler.duration(252) == "4m 12s")
    }

    @Test(arguments: ["(", "-", "+", "sqrt", "2^", "(-", "sqrt("])
    func endlessNestingIsntSums(piece: String) {
        #expect(QuickAnswers.answer(String(repeating: piece, count: 20_000) + "1") == nil)
    }

    @Test func ordinarySumsStillWork() {
        #expect(QuickAnswers.answer("((2+3)*4)^2") != nil)
        #expect(QuickAnswers.answer("1" + String(repeating: "+1", count: 300)) != nil)
    }
}
