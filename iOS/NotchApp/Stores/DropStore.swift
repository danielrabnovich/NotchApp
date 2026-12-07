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
    nonisolated private static let outbox = LocalFile.folder.appending(path: "To Mac", directoryHint: .isDirectory)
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
    /// Returns how many went; folders and files over 40 MB don't. Copied into the outbox off the
    /// main thread (up to 40 MB each).
    @discardableResult
    func send(_ urls: [URL], to macID: String?) async -> Int {
        let ready = await Task.detached(priority: .userInitiated) {
            urls.compactMap { url in
                Self.ready(name: url.lastPathComponent, macID: macID) { copy in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= SyncDrop.maxSize else { return nil }
                    return (try? FileManager.default.copyItem(at: url, to: copy)) != nil ? size : nil
                }
            }
        }.value
        queue(ready)
        return ready.count
    }

    /// Sends data (a photo, say) under a name.
    @discardableResult
    func send(_ data: Data, named name: String, to macID: String?) async -> Int {
        guard data.count <= SyncDrop.maxSize else { return 0 }
        let ready = await Task.detached(priority: .userInitiated) {
            Self.ready(name: name, macID: macID) { file in (try? data.write(to: file)) != nil ? data.count : nil }
        }.value
        queue(ready.map { [$0] } ?? [])
        return ready == nil ? 0 : 1
    }

    /// A drop with its file in a folder of its own in the outbox, put there by `place` (which says
    /// how big it is, or nil if it couldn't).
    nonisolated private static func ready(name: String, macID: String?, place: (URL) -> Int?) -> (drop: SyncDrop, file: URL)? {
        let id = UUID()
        let dir = outbox.appending(path: id.uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: name)
        guard let size = place(file) else {
            try? FileManager.default.removeItem(at: dir)
            return nil
        }
        return (SyncDrop(id: id, name: name, size: size, toMac: true, macID: macID), file)
    }

    private func queue(_ ready: [(drop: SyncDrop, file: URL)]) {
        guard !ready.isEmpty else { return }
        for (drop, file) in ready {
            outgoing[drop.id] = (drop, file)
            sending.append(drop)
        }
        onSend(ready.flatMap { [SyncItemID(.drop, $0.drop.syncID)] + $0.drop.partIDs })
    }

    /// What the share sheet left to send.
    /// Each in a folder of its own (so two "image.jpg"s don't collide).
    func sendShared(to macID: String?) async {
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.shareOutbox, includingPropertiesForKeys: nil)) ?? []
        let files = folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        guard !files.isEmpty else { return }
        await send(files, to: macID)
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
