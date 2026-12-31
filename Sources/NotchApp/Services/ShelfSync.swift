import AppKit
import Foundation
import NotchSync
import UserNotifications

/// The Shelf across devices, through iCloud: Send to iPhone on a file here, and what the phone's
/// Send to Mac sends landing on this Shelf. A file travels in pieces inside encrypted records
/// (`SyncDrop`), so it's end-to-end encrypted like everything else NotchApp syncs. Up to 40 MB;
/// whoever receives it deletes it from iCloud, and a send nobody picked up goes after a day.
@MainActor
final class ShelfSync {
    static let shared = ShelfSync()

    /// Sent from here and not yet picked up: the drop and where its file is kept meanwhile.
    private var outgoing: [UUID: (drop: SyncDrop, file: URL)] = [:]
    /// From the phone: drops whose parts are still arriving.
    private var incoming: [UUID: SyncDrop] = [:]
    private var seenParts: [UUID: Set<Int>] = [:]

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchApp/Shelf Sync", isDirectory: true)
    }
    private let assembler = DropAssembler(folder: ShelfSync.folder.appendingPathComponent("Incoming", isDirectory: true))
    private static let outbox = folder.appendingPathComponent("Outgoing", isDirectory: true)

    var syncIDs: [SyncItemID] {
        outgoing.values.flatMap { [SyncItemID(.drop, $0.drop.syncID)] + $0.drop.partIDs }
    }

    func value(_ item: SyncItemID) -> (any Syncable)? {
        switch item.kind {
        case .drop: UUID(uuidString: item.id).flatMap { outgoing[$0]?.drop }
        case .dropPart:
            Self.split(item.id).flatMap { id, index in
                outgoing[id].flatMap { SyncDropPart.read($0.file, drop: id, index: index) }
            }
        default: nil
        }
    }

    /// "UUID-3" → the drop and the part's number.
    private static func split(_ id: String) -> (UUID, Int)? {
        guard let dash = id.lastIndex(of: "-"), let index = Int(id[id.index(after: dash)...]),
              let drop = UUID(uuidString: String(id[..<dash])) else { return nil }
        return (drop, index)
    }

    // MARK: Sending

    var canSend: Bool { MacSync.shared.isOn }

    /// Sends files to the phone. Folders and files over the limit are skipped; returns how many went.
    @discardableResult
    func send(_ urls: [URL]) -> Int {
        guard canSend else { return 0 }
        expireOld()
        var sent = 0
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
                  let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  size <= SyncDrop.maxSize else { continue }
            let drop = SyncDrop(name: url.lastPathComponent, size: size, toMac: false, macID: MacPresence.macID)
            // A copy, so the file can be moved or changed meanwhile without spoiling the send.
            let dir = Self.outbox.appendingPathComponent(drop.id.uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appendingPathComponent(url.lastPathComponent)
            guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { continue }
            outgoing[drop.id] = (drop, copy)
            MacSync.shared.changed([SyncItemID(.drop, drop.syncID)] + drop.partIDs)
            sent += 1
        }
        DebugHooks.log("Shelf sync: sending \(sent) to iPhone")
        Task { await MacSync.shared.syncNow() }
        return sent
    }

    /// A day on, nobody took it: out of iCloud, and its copy here goes too.
    private func expireOld() {
        let old = outgoing.values.filter { Date().timeIntervalSince($0.drop.created) > 24 * 3600 }
        for (drop, file) in old { forget(drop, file: file) }
    }

    private func forget(_ drop: SyncDrop, file: URL) {
        outgoing[drop.id] = nil
        MacSync.shared.deleted([SyncItemID(.drop, drop.syncID)] + drop.partIDs)
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    // MARK: Receiving

    func apply(drops: [SyncDrop], parts: [SyncDropPart], deleted: [(SyncKind, String)]) {
        for drop in drops where drop.toMac && (drop.macID == nil || drop.macID == MacPresence.macID) {
            incoming[drop.id] = drop
        }
        for part in parts where outgoing[part.drop] == nil {
            assembler.store(part)
            seenParts[part.drop, default: []].insert(part.index)
        }
        // The phone picked up one of ours: its copy here can go.
        for (kind, id) in deleted where kind == .drop {
            if let uuid = UUID(uuidString: id), let sent = outgoing[uuid] {
                outgoing[uuid] = nil
                try? FileManager.default.removeItem(at: sent.file.deletingLastPathComponent())
            }
        }
        for drop in incoming.values { finishIfComplete(drop) }
    }

    private func finishIfComplete(_ drop: SyncDrop) {
        guard (seenParts[drop.id]?.count ?? 0) >= drop.parts || drop.parts == 0,
              let file = assembler.finish(drop, into: ShelfStore.keptFolder) else { return }
        incoming[drop.id] = nil
        seenParts[drop.id] = nil
        // Pinned: it was sent here to be kept, and nobody's at the Mac to see it expire.
        ShelfStore.shared.add([file], pinned: true, copy: false)
        MacSync.shared.deleted([SyncItemID(.drop, drop.syncID)] + drop.partIDs)
        DebugHooks.log("Shelf sync: \(drop.name) from iPhone is on the Shelf")
        let content = UNMutableNotificationContent()
        content.title = "From your iPhone"
        content.body = "\(drop.name) is on the Shelf."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "drop-\(drop.id)", content: content, trigger: nil))
    }
}
