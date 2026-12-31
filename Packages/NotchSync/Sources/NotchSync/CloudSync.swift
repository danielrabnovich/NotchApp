import CloudKit
import Foundation
import os

/// Identifies one synced item: its kind and its own ID.
public struct SyncItemID: Hashable, Sendable {
    public let kind: SyncKind
    public let id: String
    public init(_ kind: SyncKind, _ id: String) {
        self.kind = kind
        self.id = id
    }
}

/// The app's side of sync: where values are read from when they're sent, and where other devices'
/// changes are written to.
public protocol SyncDataSource: AnyObject, Sendable {
    /// The value as it is now, or nil when it's gone (its pending save is then dropped).
    func currentValue(_ item: SyncItemID) async -> (any Syncable)?
    /// Everything there is: sent on the first sync and after signing in to another account.
    func allItems() async -> [SyncItemID]
    /// Changes from other devices (or merges): store them without reporting them back to sync.
    func apply(_ changes: [SyncChange]) async
}

/// Keeps the app's synced things in step with iCloud, through CKSyncEngine: it sends what changed
/// here, fetches what changed elsewhere (CloudKit pushes wake it), retries when offline and merges
/// conflicts. Start it once the app's stores have loaded.
public actor CloudSync: CKSyncEngineDelegate {
    public enum Status: Sendable, Equatable {
        /// Not started: no iCloud capability in this build, or not signed in.
        case off(String)
        case syncing
        case upToDate(Date?)
        case failed(String)
    }

    private let containerID: String
    private let persistence: SyncPersistence
    private let log = Logger(subsystem: "NotchSync", category: "sync")
    private var ledger: SyncLedger
    private var engine: CKSyncEngine?
    private var source: (any SyncDataSource)?
    /// Changes reported before the engine started, sent once it does.
    private var early: [CKSyncEngine.PendingRecordZoneChange] = []
    private var onStatus: (@Sendable (Status) -> Void)?
    /// Between `start` being called and the engine existing (it waits on iCloud meanwhile).
    private var starting = false
    public private(set) var status: Status = .off("Not started") {
        didSet { if status != oldValue { onStatus?(status) } }
    }

    /// - Parameters:
    ///   - containerID: the iCloud container both apps share, e.g. "iCloud.com.notchapp.NotchApp".
    ///   - persistence: where sync's own bookkeeping is kept.
    public init(containerID: String, persistence: SyncPersistence) {
        self.containerID = containerID
        self.persistence = persistence
        ledger = SyncLedger.load(from: persistence)
    }

    /// Starts syncing. Call it only from a build signed with iCloud (`SyncAvailability`): CloudKit
    /// stops the app when it's touched without the capability.
    /// - Parameter resendAll: offer everything again (merges settle what's already the same):
    ///   after sync was turned off for a while, when changes here weren't reported.
    ///   - resume: sync was turned on again here after it was stopped everywhere
    ///     (`eraseEverywhere`): take the stop down, so the other devices sync again too.
    public func start(source: any SyncDataSource, resendAll: Bool = false, resume: Bool = false,
                      onStatus: (@Sendable (Status) -> Void)? = nil) async {
        guard engine == nil, !starting else { return }
        starting = true
        defer { starting = false }
        self.source = source
        self.onStatus = onStatus
        let container = CKContainer(identifier: containerID)
        do {
            guard try await container.accountStatus() == .available else {
                status = .off("Sign in to iCloud to sync")
                return
            }
        } catch {
            status = .off("iCloud isn't reachable: \(error.localizedDescription)")
            return
        }
        if resume {
            await takeDownStop(container.privateCloudDatabase)
        } else if await isStoppedEverywhere(container.privateCloudDatabase) {
            status = .off(Self.stoppedText)
            return
        }
        let firstRun = ledger.engineState == nil
        let config = CKSyncEngine.Configuration(database: container.privateCloudDatabase,
                                                stateSerialization: ledger.engineState, delegate: self)
        let engine = CKSyncEngine(config)
        self.engine = engine
        status = .upToDate(ledger.lastSync)
        await noteAgreement(engine: engine, mayDiffer: firstRun || resendAll)
        if firstRun {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: RecordCodec.zoneID))])
            await queueEverything()
        } else if resendAll {
            await queueEverything()
        }
        if !early.isEmpty {
            engine.state.add(pendingRecordZoneChanges: early)
            early = []
        }
    }

    /// Stops syncing until `start` is called again. Nothing is lost: the saved state lets the next
    /// start fetch everything that changed meanwhile.
    public func stop() async {
        flush()
        guard let engine else { return }
        await engine.cancelOperations()
        self.engine = nil
        early = []
        status = .off("Turned off")
    }

    /// Something changed here: send it.
    /// Started and talking to iCloud (a launch in the background starts it a moment later).
    public var isRunning: Bool { engine != nil }

    public func changed(_ item: SyncItemID) {
        queue(.saveRecord(RecordCodec.recordID(item.kind, id: item.id)))
    }

    public func changed(_ items: [SyncItemID]) {
        for item in items { changed(item) }
    }

    /// Something was deleted here: delete it everywhere.
    public func deleted(_ item: SyncItemID) {
        let id = RecordCodec.recordID(item.kind, id: item.id)
        queue(.deleteRecord(id))
    }

    /// Fetches and sends now, instead of when CloudKit next schedules it (pull to refresh, launch,
    /// the Mac's regular check, each reply to the phone).
    ///
    /// One at a time: the actor lets a second call in while the first awaits CloudKit. A call made
    /// during a sync waits for it, and the sync then goes round once more for whatever the call
    /// wanted sent.
    public func syncNow() async {
        if let syncing {
            syncAgain = true
            await syncing.value
            return
        }
        // Detached: a sync is often asked for from inside one of the engine's delegate callbacks
        // (a phone request arrives in a fetch, its answer asks to sync), and a Task made there
        // inherits that. CloudKit then stops the app: "Cannot await a call into CKSyncEngine from
        // within a delegate callback if that function will end up calling back into the delegate"
        // (CKSyncEngine.swift:318). The Mac went down six times on 2 Dec so.
        let task = Task.detached { await self.syncWhileAsked() }
        syncing = task
        await task.value
        syncing = nil
    }

    private var syncing: Task<Void, Never>?
    private var syncAgain = false
    private func syncWhileAsked() async {
        repeat {
            syncAgain = false
            await syncOnce()
        } while syncAgain
    }

    /// Fetches through the engine and with our own token (`pull`, for changes the engine would
    /// answer from its own records), then sends what's waiting.
    private func syncOnce() async {
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
            await pull(engine: engine)
            if !engine.state.pendingRecordZoneChanges.isEmpty || !engine.state.pendingDatabaseChanges.isEmpty {
                try await engine.sendChanges()
            }
        } catch {
            log.error("Sync failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
    }

    /// Reads what changed in our zone straight from iCloud, with our own change token.
    ///
    /// CKSyncEngine fetches when a push says something changed, and otherwise answers "nothing new"
    /// from its own records without asking. A copy that gets no pushes (a development-signed Mac
    /// talking to Production, a phone with push off) would never see other devices' changes. What
    /// this finds may arrive through the engine too: the merge makes the second copy a no-op.
    /// The IDs of every record of one kind in the zone, read from the start (not since the last
    /// fetch) and without their contents: for finding what an earlier launch left behind.
    public func allIDs(of kind: SyncKind) async -> [String] {
        let database = CKContainer(identifier: containerID).privateCloudDatabase
        var token: CKServerChangeToken?
        var ids: [String] = []
        do {
            var more = true
            while more {
                let changes = try await database.recordZoneChanges(inZoneWith: RecordCodec.zoneID, since: token, desiredKeys: [])
                for id in changes.modificationResultsByID.keys {
                    if let (k, item) = RecordCodec.parse(id), k == kind { ids.append(item) }
                }
                token = changes.changeToken
                more = changes.moreComing
            }
        } catch {
            log.error("Listing \(kind.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        return ids
    }

    /// Those records, read in full.
    public func values(of kind: SyncKind, ids: [String]) async -> [any Syncable] {
        guard !ids.isEmpty else { return [] }
        let database = CKContainer(identifier: containerID).privateCloudDatabase
        let found = (try? await database.records(for: ids.map { RecordCodec.recordID(kind, id: $0) })) ?? [:]
        return found.values.compactMap { try? $0.get() }.compactMap { try? RecordCodec.decode($0) }
    }

    private func pull(engine: CKSyncEngine) async {
        let database = CKContainer(identifier: containerID).privateCloudDatabase
        var token = ledger.pullToken.flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        do {
            var more = true
            while more {
                let changes = try await database.recordZoneChanges(inZoneWith: RecordCodec.zoneID, since: token)
                let records = changes.modificationResultsByID.values.compactMap { try? $0.get().record }
                let deletions = changes.deletions.map(\.recordID)
                if !records.isEmpty || !deletions.isEmpty {
                    log.notice("Pulled \(records.count) changed, \(deletions.count) deleted")
                    await receive(records, deletions: deletions, engine: engine)
                }
                token = changes.changeToken
                more = changes.moreComing
            }
            ledger.pullToken = token.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
            save()
        } catch let error as CKError where error.code == .changeTokenExpired {
            ledger.pullToken = nil // Read the zone from the start next time.
            save()
        } catch let error as CKError where error.code == .zoneNotFound {
            // Nothing uploaded yet; the engine makes the zone with the first save.
        } catch {
            log.error("Pull failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func queue(_ change: CKSyncEngine.PendingRecordZoneChange) {
        if let engine { engine.state.add(pendingRecordZoneChanges: [change]) } else { early.append(change) }
    }

    private func queueEverything() async {
        guard let engine, let source else { return }
        let items = await source.allItems()
        engine.state.add(pendingRecordZoneChanges: items.map { .saveRecord(RecordCodec.recordID($0.kind, id: $0.id)) })
    }

    /// Writes the ledger once things go quiet for a couple of seconds. The engine reports its state
    /// several times for each send or fetch, and the ledger (system fields for every record) runs to
    /// hundreds of KB, sealed and written whole each time. Losing the last moments to a crash only
    /// means the engine asks again for what it already had.
    private func save() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }
    private var saveTask: Task<Void, Never>?

    private func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        ledger.save(to: persistence)
    }

    /// Writes what's waiting now: before the app may be suspended (a notification's button,
    /// going to the background) or sync stops.
    public func flush() {
        if saveTask != nil { saveNow() }
    }

    // MARK: - CKSyncEngineDelegate

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            ledger.engineState = update.stateSerialization
            save()

        case .accountChange(let change):
            await accountChanged(change.changeType, engine: syncEngine)

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == RecordCodec.zoneID {
                await zoneDeleted(deletion.reason, engine: syncEngine)
            }

        case .fetchedRecordZoneChanges(let changes):
            log.notice("Fetched \(changes.modifications.count) changed, \(changes.deletions.count) deleted")
            await receive(changes.modifications.map(\.record), deletions: changes.deletions.map(\.recordID),
                          engine: syncEngine)

        case .sentRecordZoneChanges(let sent):
            log.notice("Sent \(sent.savedRecords.count) saved, \(sent.deletedRecordIDs.count) deleted, \(sent.failedRecordSaves.count) failed")
            for record in sent.savedRecords {
                ledger.systemFields[record.recordID.recordName] = RecordCodec.systemFields(of: record)
                if record.recordID == Self.noteID, let sentNote {
                    ledger.agreedNote = .init(sentNote, saved: record.modificationDate)
                }
            }
            for id in sent.deletedRecordIDs { ledger.systemFields[id.recordName] = nil }
            var merged: [SyncChange] = []
            for failure in sent.failedRecordSaves {
                if let change = await saveFailed(failure.record, error: failure.error, engine: syncEngine) {
                    merged.append(change)
                }
            }
            if !merged.isEmpty { await source?.apply(merged) }
            save()

        case .willFetchChanges:
            status = .syncing

        case .willSendChanges:
            status = .syncing

        case .didFetchChanges, .didSendChanges:
            ledger.lastSync = Date()
            status = .upToDate(ledger.lastSync)
            save()

        default:
            break
        }
    }

    public func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                          syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        guard !changes.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { id in
            await self.recordToSend(id, engine: syncEngine)
        }
    }

    // MARK: - Sending

    /// The record for a pending save, from the value as it is now.
    private func recordToSend(_ id: CKRecord.ID, engine: CKSyncEngine) async -> CKRecord? {
        guard let (kind, itemID) = RecordCodec.parse(id),
              let value = await source?.currentValue(SyncItemID(kind, itemID)) else {
            // Gone since it was queued (a delete follows), or not ours.
            engine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
            return nil
        }
        if id == Self.noteID { sentNote = value as? SyncNote }
        do {
            return try RecordCodec.record(for: value, systemFields: ledger.systemFields[id.recordName])
        } catch {
            log.error("Couldn't encode \(id.recordName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            engine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
            return nil
        }
    }

    private func saveFailed(_ record: CKRecord, error: CKError, engine: CKSyncEngine) async -> SyncChange? {
        let id = record.recordID
        switch error.code {
        case .serverRecordChanged:
            // Another device saved first: merge with what it saved, and send the result if it differs.
            guard let server = error.serverRecord else { return nil }
            ledger.systemFields[id.recordName] = RecordCodec.systemFields(of: server)
            guard let remote = decoded(server) else { return nil }
            return await reconcile(remote, saved: server.modificationDate, engine: engine)
        case .zoneNotFound:
            // The zone was deleted (or never made): make it, then send again.
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: RecordCodec.zoneID))])
            ledger.systemFields[id.recordName] = nil
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
        case .unknownItem:
            // Our system fields name a record the server no longer has: send it as new.
            ledger.systemFields[id.recordName] = nil
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
        case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .notAuthenticated,
             .operationCancelled, .requestRateLimited:
            break // The engine tries again by itself.
        default:
            log.error("Couldn't save \(id.recordName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
        return nil
    }

    // MARK: - Receiving

    /// Other devices' changes, from the engine's fetch or our own pull: merged, stored here, and
    /// sent back when the merge differs from what the server has.
    private func receive(_ records: [CKRecord], deletions: [CKRecord.ID], engine: CKSyncEngine) async {
        var incoming: [SyncChange] = []
        for record in records {
            guard RecordCodec.parse(record.recordID) != nil else { continue }
            // Read before our own last save went up, and only arriving now: it would undo that save.
            if record.recordID == Self.noteID, let known = ledger.agreedNote?.saved, let saved = record.modificationDate, saved < known { continue }
            ledger.systemFields[record.recordID.recordName] = RecordCodec.systemFields(of: record)
            guard let remote = decoded(record) else { continue }
            if let change = await reconcile(remote, saved: record.modificationDate, engine: engine) { incoming.append(change) }
        }
        for id in deletions {
            guard let (kind, itemID) = RecordCodec.parse(id) else { continue }
            ledger.systemFields[id.recordName] = nil
            // Already gone here (deleted here, or delivered twice): nothing to do.
            guard await source?.currentValue(SyncItemID(kind, itemID)) != nil else { continue }
            incoming.append(.deleted(kind, id: itemID))
        }
        if !incoming.isEmpty { await source?.apply(incoming) }
        save()
    }

    private func decoded(_ record: CKRecord) -> (any Syncable)? {
        do { return try RecordCodec.decode(record) } catch {
            log.error("Skipped \(record.recordID.recordName, privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Another device's value against ours: what to store here (nil when ours already is it), and
    /// a save queued when the merge differs from what the server has.
    private func reconcile(_ remote: any Syncable, saved: Date?, engine: CKSyncEngine) async -> SyncChange? {
        let item = SyncItemID(type(of: remote).kind, remote.syncID)
        let local = await source?.currentValue(item)
        let outcome: MergeOutcome
        if let note = remote as? SyncNote, note.id == SyncNote.scratchpad {
            outcome = Self.settle(remote: note, local: local as? SyncNote, agreed: ledger.agreedNote)
            ledger.agreedNote = .init(note, saved: saved)
        } else {
            outcome = Self.merge(remote: remote, local: local)
        }
        if outcome.sendBack {
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(RecordCodec.recordID(item.kind, id: item.id))])
        }
        return outcome.storeHere ? SyncChange(outcome.value) : nil
    }

    struct MergeOutcome {
        let value: any Syncable
        /// It differs from what this device has.
        let storeHere: Bool
        /// It differs from what the server has.
        let sendBack: Bool
    }

    /// The note's own rule. Merging is for when both sides typed since they last agreed; when only one did, its
    /// text simply stands, deletions and all.
    static func settle(remote: SyncNote, local: SyncNote?, agreed: SyncLedger.AgreedNote?) -> MergeOutcome {
        guard let local else { return MergeOutcome(value: remote, storeHere: true, sendBack: false) }
        if local.text == remote.text { return MergeOutcome(value: local, storeHere: false, sendBack: false) }
        if let agreed {
            if agreed.matches(local) { return MergeOutcome(value: remote, storeHere: true, sendBack: false) }
            if agreed.matches(remote) { return MergeOutcome(value: local, storeHere: false, sendBack: true) }
        }
        return merge(remote: remote, local: local)
    }

    static let noteID = RecordCodec.recordID(.note, id: SyncNote.scratchpad)
    /// The note as last handed to the engine to save.
    private var sentNote: SyncNote?

    /// The first start of a version that keeps track: a note that was synced, with nothing waiting to go up,
    /// is what iCloud has.
    private func noteAgreement(engine: CKSyncEngine, mayDiffer: Bool) async {
        let changes = engine.state.pendingRecordZoneChanges + early
        guard ledger.agreedNote == nil, !mayDiffer, ledger.systemFields[Self.noteID.recordName] != nil,
              !changes.contains(.saveRecord(Self.noteID)),
              let note = await source?.currentValue(SyncItemID(.note, SyncNote.scratchpad)) as? SyncNote else { return }
        ledger.agreedNote = .init(note)
    }

    static func merge(remote: any Syncable, local: (any Syncable)?) -> MergeOutcome {
        func open<T: Syncable>(_ remote: T) -> MergeOutcome {
            guard let local = local as? T else { return MergeOutcome(value: remote, storeHere: true, sendBack: false) }
            let merged = T.merge(local: local, remote: remote)
            return MergeOutcome(value: merged, storeHere: merged != local, sendBack: merged != remote)
        }
        return open(remote)
    }

    // MARK: - Deleting everything

    /// What sync says on a device after a Mac deleted NotchApp's iCloud data.
    public static let stoppedText = "Stopped: NotchApp's iCloud data was deleted from a Mac. Turn on iPhone Link there to start again."

    /// The stop: a record in a zone of its own, so it outlives the data zone being deleted. An
    /// "Item" with no payload (a type Production already has), whose being there is the message.
    static let controlZone = CKRecordZone.ID(zoneName: "Control", ownerName: CKCurrentUserDefaultName)
    static let stopID = CKRecord.ID(recordName: "stopped", zoneID: controlZone)

    /// Deletes everything NotchApp keeps in iCloud and stops sync on every device: first the stop
    /// goes up (each device checks for it before putting its copy back), then the data zone goes.
    /// What's on each device stays there. Sync starts again when it's turned on (`resume`).
    public func eraseEverywhere() async throws {
        let database = CKContainer(identifier: containerID).privateCloudDatabase
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: Self.controlZone)], deleting: [])
        let stop = CKRecord(recordType: SyncKind.clip.recordType, recordID: Self.stopID)
        stop[RecordCodec.schemaKey] = RecordCodec.schema
        let (saved, _) = try await database.modifyRecords(saving: [stop], deleting: [], savePolicy: .allKeys)
        _ = try saved[Self.stopID]?.get()
        if let engine {
            await engine.cancelOperations()
            self.engine = nil
        }
        let (_, deleted) = try await database.modifyRecordZones(saving: [], deleting: [RecordCodec.zoneID])
        do { try deleted[RecordCodec.zoneID]?.get() } catch let error as CKError where error.code == .zoneNotFound {}
        early = []
        ledger = SyncLedger()
        saveNow()
        status = .off("NotchApp's iCloud data was deleted, and sync is off on every device.")
        log.notice("Erased NotchApp's iCloud data")
    }

    /// The stop is up. Unreachable iCloud counts as no: being offline mustn't stop sync for good.
    private func isStoppedEverywhere(_ database: CKDatabase) async -> Bool {
        do {
            _ = try await database.record(for: Self.stopID)
            return true
        } catch {
            return false
        }
    }

    private func takeDownStop(_ database: CKDatabase) async {
        _ = try? await database.modifyRecords(saving: [], deleting: [Self.stopID])
    }

    // MARK: - Account and zone

    private func accountChanged(_ type: CKSyncEngine.Event.AccountChange.ChangeType, engine: CKSyncEngine) async {
        switch type {
        case .signIn:
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: RecordCodec.zoneID))])
            await queueEverything()
            status = .upToDate(ledger.lastSync)
        case .switchAccounts:
            // Another person's iCloud: forget what we knew of the old one, and offer ours to the new.
            ledger.systemFields = [:]
            ledger.agreedNote = nil
            ledger.pullToken = nil
            ledger.lastSync = nil
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: RecordCodec.zoneID))])
            await queueEverything()
        case .signOut:
            ledger.systemFields = [:]
            ledger.agreedNote = nil
            ledger.pullToken = nil
            status = .off("Sign in to iCloud to sync")
        @unknown default:
            break
        }
        saveNow()
    }

    private func zoneDeleted(_ reason: CKDatabase.DatabaseChange.Deletion.Reason, engine: CKSyncEngine) async {
        ledger.systemFields = [:]
        ledger.agreedNote = nil
        ledger.pullToken = nil
        switch reason {
        case .purged:
            // The person removed NotchApp's iCloud data in Settings: keep it that way. What's on
            // this device stays; only new changes go up again (into a new zone).
            log.notice("NotchApp's iCloud data was removed")
        case .deleted where await isStoppedEverywhere(engine.database):
            // Deleted on purpose (Delete iCloud Data on a Mac): stop here too, rather than put it
            // all back. What's on this device stays.
            await engine.cancelOperations()
            self.engine = nil
            early = []
            ledger = SyncLedger()
            status = .off(Self.stoppedText)
            log.notice("Sync was stopped everywhere")
        case .deleted, .encryptedDataReset:
            // Deleted by another copy, or the iCloud Keychain was reset (so the encrypted fields up
            // there are unreadable): send everything again, under the current keys.
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: RecordCodec.zoneID))])
            await queueEverything()
        @unknown default:
            break
        }
        saveNow()
    }
}

/// Whether this copy can use iCloud at all.
public enum SyncAvailability {
    /// Signed with the CloudKit capability. Touching CloudKit without it stops the app, and the Mac
    /// app is built outside Xcode, so it checks before starting sync.
    public static var hasCloudKitEntitlement: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil)
        else { return false }
        return (value as? [String])?.contains("CloudKit") == true
        #else
        return true
        #endif
    }

    /// "Development" or "Production": which CloudKit database this copy talks to. Each has its own
    /// data, so sync's bookkeeping is kept per environment.
    public static var cloudKitEnvironment: String {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-environment" as CFString, nil)
        else { return "Development" }
        return (value as? String) ?? (value as? [String])?.first ?? "Development"
        #else
        return "Production"
        #endif
    }
}
