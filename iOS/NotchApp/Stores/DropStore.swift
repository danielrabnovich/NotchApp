import Foundation
import NotchSync
import Observation
import UIKit
import UserNotifications

/// The Shelf across devices, the phone's side: files a Mac sent with Send to iPhone, put together
/// here as their pieces arrive, and files sent from here to the Mac's Shelf (from the Clipboard
/// tab or the share sheet). Each file travels in pieces inside encrypted records (`SyncDrop`);
/// whoever receives it deletes it from iCloud.
@MainActor @Observable
final class DropStore {
    struct Received: Identifiable, Equatable {
        let url: URL
        let date: Date
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    private(set) var received: [Received] = []
    /// Sent from here, until the Mac has it.
    private(set) var sending: [SyncDrop] = []
    @ObservationIgnored var onSend: ([SyncItemID]) -> Void = { _ in }
    @ObservationIgnored var onDelete: ([SyncItemID]) -> Void = { _ in }

    @ObservationIgnored private var outgoing: [UUID: (drop: SyncDrop, file: URL)] = [:]
    @ObservationIgnored private var incoming: [UUID: SyncDrop] = [:]
    @ObservationIgnored private var seenParts: [UUID: Set<Int>] = [:]

    /// What's arrived, kept in the app's own folder (protected by the passcode).
    static let inbox = LocalFile.folder.appending(path: "From Mac", directoryHint: .isDirectory)
    private static let pieces = LocalFile.folder.appending(path: "Drop Pieces", directoryHint: .isDirectory)
    private static let outbox = LocalFile.folder.appending(path: "To Mac", directoryHint: .isDirectory)
    /// Where the share extension leaves files for the app to send (App Group, so both can reach it).
    static var shareOutbox: URL { AppGroup.sendToMac }
    private let assembler = DropAssembler(folder: DropStore.pieces)

    init() { reload() }

    private func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.inbox, includingPropertiesForKeys: [.creationDateKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        received = urls.map { url in
            Received(url: url, date: (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast)
        }
        .sorted { $0.date > $1.date }
    }

    // MARK: Sync

    var syncIDs: [SyncItemID] { outgoing.values.flatMap { [SyncItemID(.drop, $0.drop.syncID)] + $0.drop.partIDs } }

    func value(_ item: SyncItemID) -> (any Syncable)? {
        switch item.kind {
        case .drop: UUID(uuidString: item.id).flatMap { outgoing[$0]?.drop }
        case .dropPart:
            Self.split(item.id).flatMap { id, index in outgoing[id].flatMap { SyncDropPart.read($0.file, drop: id, index: index) } }
        default: nil
        }
    }

    private static func split(_ id: String) -> (UUID, Int)? {
        guard let dash = id.lastIndex(of: "-"), let index = Int(id[id.index(after: dash)...]),
              let drop = UUID(uuidString: String(id[..<dash])) else { return nil }
        return (drop, index)
    }

    func apply(drops: [SyncDrop], parts: [SyncDropPart], deleted: [(SyncKind, String)]) {
        for drop in drops where !drop.toMac { incoming[drop.id] = drop }
        for part in parts where outgoing[part.drop] == nil {
            assembler.store(part)
            seenParts[part.drop, default: []].insert(part.index)
        }
        // The Mac has one of ours: the copy kept for sending can go.
        for (kind, id) in deleted where kind == .drop {
            guard let uuid = UUID(uuidString: id), let sent = outgoing[uuid] else { continue }
            outgoing[uuid] = nil
            sending.removeAll { $0.id == uuid }
            try? FileManager.default.removeItem(at: sent.file.deletingLastPathComponent())
        }
        for drop in incoming.values {
            guard (seenParts[drop.id]?.count ?? 0) >= drop.parts,
                  assembler.finish(drop, into: Self.inbox) != nil else { continue }
            incoming[drop.id] = nil
            seenParts[drop.id] = nil
            onDelete([SyncItemID(.drop, drop.syncID)] + drop.partIDs)
            reload()
            if UIApplication.shared.applicationState != .active {
                let content = UNMutableNotificationContent()
                content.title = "From your Mac"
                content.body = "\(drop.name) is in NotchApp's Shelf."
                content.threadIdentifier = "drops"
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "drop-\(drop.id)", content: content, trigger: nil))
            }
        }
    }

    // MARK: Sending

    /// Sends files to the Mac's Shelf (`macID`: one Mac, or nil for whichever picks it up).
    /// Returns how many went; folders and files over 40 MB don't.
    @discardableResult
    func send(_ urls: [URL], to macID: String?) -> Int {
        var items: [SyncItemID] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= SyncDrop.maxSize else { continue }
            let drop = SyncDrop(name: url.lastPathComponent, size: size, toMac: true, macID: macID)
            let dir = Self.outbox.appending(path: drop.id.uuidString, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appending(path: url.lastPathComponent)
            guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { continue }
            outgoing[drop.id] = (drop, copy)
            sending.append(drop)
            items += [SyncItemID(.drop, drop.syncID)] + drop.partIDs
        }
        if !items.isEmpty { onSend(items) }
        return items.isEmpty ? 0 : urls.count
    }

    /// Sends data (a photo, say) under a name.
    @discardableResult
    func send(_ data: Data, named name: String, to macID: String?) -> Int {
        let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let url = tmp.appending(path: name)
        guard (try? data.write(to: url)) != nil else { return 0 }
        defer { try? FileManager.default.removeItem(at: tmp) }
        return send([url], to: macID)
    }

    /// What the share sheet left to send.
    /// Each in a folder of its own (so two "image.jpg"s don't collide).
    func sendShared(to macID: String?) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.shareOutbox, includingPropertiesForKeys: nil)) ?? []
        let files = folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        guard !files.isEmpty else { return }
        send(files, to: macID)
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    func remove(_ file: Received) {
        try? FileManager.default.removeItem(at: file.url)
        reload()
    }

    #if DEBUG
    func showDemo(_ files: [Received], sending: [SyncDrop]) {
        received = files
        self.sending = sending
    }
    #endif
}
