import CloudKit
import Foundation
import Testing
@testable import NotchSync

@Suite struct RecordCodecTests {
    @Test func taskRoundTripsThroughAnEncryptedField() throws {
        let task = SyncTask(title: "Call the bank", note: "before 5", link: URL(string: "https://example.com"),
                            linkKind: "web", due: Date(timeIntervalSince1970: 1_800_000_000),
                            modified: Date(timeIntervalSince1970: 1_790_000_000.123))
        let record = try RecordCodec.record(for: task)
        #expect(record.recordType == "Task")
        #expect(record.recordID.recordName == "Task.\(task.id.uuidString)")
        #expect(record.recordID.zoneID == RecordCodec.zoneID)
        // Nothing of the task is in a plain field.
        #expect(record.encryptedValues.allKeys() == ["payload"])
        #expect(Set(record.allKeys()).subtracting(record.encryptedValues.allKeys()) == ["schema"])
        let back = try RecordCodec.decode(SyncTask.self, from: record)
        #expect(back == task)
        // Exactly equal, sub-millisecond dates included (otherwise every sync looks like a change).
        let now = SyncTask(title: "now")
        #expect(try RecordCodec.decode(SyncTask.self, from: RecordCodec.record(for: now)) == now)
    }

    @Test func anyRecordDecodesByItsType() throws {
        let note = SyncNote(text: "milk\neggs", modified: Date(timeIntervalSince1970: 100))
        let value = try RecordCodec.decode(try RecordCodec.record(for: note))
        #expect(value as? SyncNote == note)
    }

    @Test func recordNamesParseBackToKindAndID() {
        let id = RecordCodec.recordID(.task, id: "6F1C.x")
        #expect(RecordCodec.parse(id)?.kind == .task)
        #expect(RecordCodec.parse(id)?.id == "6F1C.x")
        #expect(RecordCodec.parse(CKRecord.ID(recordName: "Other.1")) == nil)
        #expect(RecordCodec.parse(CKRecord.ID(recordName: "Task.")) == nil)
        #expect(RecordCodec.parse(CKRecord.ID(recordName: "nodot")) == nil)
    }

    @Test func aNewerFormatIsLeftAlone() throws {
        let record = try RecordCodec.record(for: SyncNote(text: "x"))
        record["schema"] = RecordCodec.schema + 1
        #expect(throws: RecordCodec.Failure.newerSchema(RecordCodec.schema + 1)) {
            try RecordCodec.decode(record)
        }
    }

    @Test func systemFieldsRestoreTheSameRecord() throws {
        let note = SyncNote(text: "a")
        let record = try RecordCodec.record(for: note)
        let fields = RecordCodec.systemFields(of: record)
        let rebuilt = try RecordCodec.record(for: SyncNote(text: "b"), systemFields: fields)
        #expect(rebuilt.recordID == record.recordID)
        #expect(rebuilt.recordType == record.recordType)
        #expect(try RecordCodec.decode(SyncNote.self, from: rebuilt).text == "b")
    }
}

@Suite struct MergeTests {
    let early = Date(timeIntervalSince1970: 1000)
    let late = Date(timeIntervalSince1970: 2000)

    @Test func theTaskChangedLastWins() {
        let id = UUID()
        let mine = SyncTask(id: id, title: "mine", modified: late)
        let theirs = SyncTask(id: id, title: "theirs", modified: early)
        let outcome = CloudSync.merge(remote: theirs, local: mine)
        #expect((outcome.value as? SyncTask)?.title == "mine")
        #expect(outcome.storeHere == false)
        #expect(outcome.sendBack == true)
    }

    @Test func somethingNewHereIsStored() {
        let outcome = CloudSync.merge(remote: SyncTask(title: "new"), local: nil)
        #expect(outcome.storeHere)
        #expect(!outcome.sendBack)
    }

    @Test func notesKeepBothSidesTyping() {
        let mine = SyncNote(text: "typed on the Mac", modified: early)
        let theirs = SyncNote(text: "typed on the phone", modified: late)
        let merged = SyncNote.merge(local: mine, remote: theirs)
        #expect(merged.text == "typed on the phone\n\ntyped on the Mac")
        #expect(merged.modified == late)
    }

    @Test func notesThatOnlyGrewDontDuplicate() {
        let mine = SyncNote(text: "milk", modified: early)
        let theirs = SyncNote(text: "milk\neggs", modified: late)
        #expect(SyncNote.merge(local: mine, remote: theirs).text == "milk\neggs")
        // Older copy is the longer one (a line deleted elsewhere later is lost, by design: kept text wins).
        #expect(SyncNote.merge(local: theirs, remote: SyncNote(text: "milk", modified: Date(timeIntervalSince1970: 3000))).text == "milk\neggs")
    }
}

@Suite struct NoteSettlingTests {
    /// What one side had, what each has now, and what this device should end up with and send.
    private func settle(_ agreed: String?, here: String, there: String) -> (text: String, store: Bool, send: Bool) {
        let now = Date()
        let outcome = CloudSync.settle(remote: SyncNote(text: there, modified: now.addingTimeInterval(-5)),
                                       local: SyncNote(text: here, modified: now),
                                       agreed: agreed.map { .init(SyncNote(text: $0)) })
        return ((outcome.value as! SyncNote).text, outcome.storeHere, outcome.sendBack)
    }

    @Test(arguments: [("milk\neggs\nbread", "milk\nbread"), ("Call Sam about Friday", "Call Sam"), ("Grocries", "Groceries"),
                      ("secret plan", ""), ("", "first words")])
    func anEditOnOneSideStands(before: String, after: String) {
        // Made on the other device: taken as it is, nothing sent back.
        let there = settle(before, here: before, there: after)
        #expect(there.text == after && there.store && !there.send)
        // Made here, and our own earlier save comes back: ours stays, and goes up.
        let here = settle(before, here: after, there: before)
        #expect(here.text == after && !here.store && here.send)
    }

    @Test func bothSidesTypingKeepsBoth() {
        let both = settle("milk", here: "milk, eggs", there: "milk, tea")
        #expect(both.text == "milk, eggs\n\nmilk, tea" && both.store && both.send)
    }

    @Test func theSameTextIsLeftAlone() {
        let same = settle("milk", here: "eggs", there: "eggs")
        #expect(!same.store && !same.send)
    }

    @Test func withoutAnAgreementNothingIsLost() {
        #expect(settle(nil, here: "one", there: "two").text == "one\n\ntwo")
        #expect(settle(nil, here: "", there: "two").text == "two")
    }

    @Test func aLedgerFromBeforeStillLoads() throws {
        let ledger = try JSONDecoder().decode(SyncLedger.self, from: Data(#"{"systemFields":{"Note.scratchpad":"AQID"}}"#.utf8))
        #expect(ledger.agreedNote == nil && ledger.systemFields.count == 1)
    }
}

@Suite struct LedgerTests {
    @Test func ledgerSurvivesARelaunch() throws {
        let persistence = SyncPersistence.memory()
        var ledger = SyncLedger()
        ledger.systemFields["Task.1"] = Data([1, 2, 3])
        ledger.lastSync = Date(timeIntervalSince1970: 5)
        ledger.save(to: persistence)
        #expect(SyncLedger.load(from: persistence) == ledger)
    }

    @Test func aDamagedLedgerStartsOver() {
        let persistence = SyncPersistence.memory()
        persistence.save(Data("not json".utf8))
        #expect(SyncLedger.load(from: persistence) == SyncLedger())
    }
}

@Suite struct DueDatesTests {
    @Test func aTimeComesOutOfTheTitle() throws {
        let (title, due) = DueDates.extract(from: "call mom tomorrow 5pm")
        #expect(title == "Call mom")
        let date = try #require(due)
        #expect(Calendar.current.component(.hour, from: date) == 17)
        #expect(Calendar.current.isDateInTomorrow(date))
    }

    @Test func noDateLeavesTheTextAlone() {
        let (title, due) = DueDates.extract(from: "buy milk")
        #expect(title == "buy milk")
        #expect(due == nil)
    }
}

@Suite struct ItemKindsTests {
    @Test func newKindsShareTheItemRecordType() throws {
        let agent = SyncAgent(id: "claude:abc", tool: "claude", toolName: "Claude Code", title: "Fix sync", project: "NotchApp",
                              state: .waiting, lastWords: "Run the tests?", updated: Date(), macID: "m1")
        let record = try RecordCodec.record(for: agent)
        #expect(record.recordType == "Item")
        #expect(record.recordID.recordName == "Agent.claude:abc")
        #expect(try RecordCodec.decode(record) as? SyncAgent == agent)

        let mac = SyncMac(id: "m1", name: "Studio", battery: nil, charging: false, pluggedIn: true,
                          playing: .init(title: "Song", artist: "Band", app: "Music", isPlaying: true), agentsOn: true)
        #expect(try RecordCodec.decode(RecordCodec.record(for: mac)) as? SyncMac == mac)
    }

    @Test func tasksKeepTheirOwnType() throws {
        #expect(try RecordCodec.record(for: SyncTask(title: "x")).recordType == "Task")
    }

    @Test func aRecordWhoseTypeDoesntMatchItsNameIsntOurs() {
        let odd = CKRecord(recordType: "Item", recordID: RecordCodec.recordID(.task, id: "1"))
        #expect(throws: RecordCodec.Failure.self) { try RecordCodec.decode(odd) }
    }
}

@Suite struct RequestTests {
    @Test func requestsAndRepliesRoundTripAsItems() throws {
        let conversation = UUID()
        let request = SyncRequest(conversation: conversation, mode: .command, text: "Play/Pause", command: .playPause)
        let record = try RecordCodec.record(for: request)
        #expect(record.recordType == "Item")
        #expect(try RecordCodec.decode(record) as? SyncRequest == request)
        let reply = SyncReply(id: request.id, conversation: conversation, state: .done, text: "**Done**",
                              sources: [.init(title: "Apple", url: URL(string: "https://apple.com")!)], files: ["a.md"], macID: "m")
        #expect(try RecordCodec.decode(RecordCodec.record(for: reply)) as? SyncReply == reply)
    }

    @Test func anUnknownCommandFromANewerPhoneDoesntDecode() throws {
        // A newer phone may know commands this Mac doesn't: the request is skipped, not misread.
        let json = #"{"id":"6F1C2D3E-0000-4000-8000-000000000001","conversation":"6F1C2D3E-0000-4000-8000-000000000002","mode":"command","text":"x","command":"launchRockets","created":0,"modified":0}"#
        #expect(throws: (any Error).self) { try JSONDecoder().decode(SyncRequest.self, from: Data(json.utf8)) }
    }
}

@Suite struct DuoStateTests {
    @Test func syncRoundsSoOnlyVisibleChangesWrite() {
        let battery = DuoState(level: 0.63, ring: .normal, bolt: false, link: .wifi, bars: 0.66, dots: 2)
        #expect(abs(battery.forSync.level - 0.65) < 0.0001)
        let cpu = DuoState(level: 0.41, cpu: true, ring: .normal, bolt: false, link: .ethernet, dots: 0)
        #expect(abs(cpu.forSync.level - 0.5) < 0.0001)
        // A flicker inside the same step doesn't change what's sent.
        var nudged = battery; nudged.level = 0.641
        #expect(nudged.forSync == battery.forSync)
    }

    @Test func aMacsDuoTravelsInItsRecord() throws {
        let duo = DuoState(level: 0.8, ring: .charging, bolt: true, link: .wifi, bars: 1, dots: 3)
        let mac = SyncMac(id: "m", name: "Mac", battery: 80, charging: true, pluggedIn: true, playing: nil, agentsOn: false, duo: duo)
        #expect((try RecordCodec.decode(RecordCodec.record(for: mac)) as? SyncMac)?.duo == duo)
    }
}

@Suite struct GuideAnswerTests {
    @Test func aPickedSpotTravelsWithTheAnswer() {
        let run = UUID()
        let answer = GuideAnswer(run: run, step: 3, decision: .here, point: [0.25, 0.75])
        let back = GuideAnswer.from(answer.json)
        #expect(back == answer)
        #expect(back?.point == [0.25, 0.75])
    }

    @Test func anAnswerWithoutASpotStillReads() {
        let json = #"{"run":"\#(UUID().uuidString)","step":2,"decision":"approve"}"#
        #expect(GuideAnswer.from(json)?.decision == .approve)
        #expect(GuideAnswer.from(json)?.point == nil)
    }
}

@Suite struct DropTests {
    @Test func aFileGoesInPiecesAndComesBackWhole() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("drop-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let bytes = Data((0..<(SyncDrop.partSize * 2 + 1234)).map { UInt8($0 % 251) })
        let source = tmp.appendingPathComponent("photo.jpg")
        try bytes.write(to: source)
        let drop = SyncDrop(name: "photo.jpg", size: bytes.count, toMac: true, macID: nil)
        #expect(drop.parts == 3)
        let assembler = DropAssembler(folder: tmp.appendingPathComponent("in"))
        // In any order, through the record codec as they'd travel.
        for i in [2, 0, 1] {
            let part = try #require(SyncDropPart.read(source, drop: drop.id, index: i))
            let back = try #require(try RecordCodec.decode(RecordCodec.record(for: part)) as? SyncDropPart)
            #expect(drop.partIDs.contains(SyncItemID(.dropPart, back.syncID)))
            if i != 1 { #expect(assembler.finish(drop, into: tmp) == nil || i == 1) }
            assembler.store(back)
        }
        let out = try #require(assembler.finish(drop, into: tmp.appendingPathComponent("out")))
        #expect(try Data(contentsOf: out) == bytes)
        #expect(out.lastPathComponent == "photo.jpg")
    }
}
