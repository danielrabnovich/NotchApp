import Foundation
import NotchSync
import Observation

/// The Mac's clipboard history, chat window conversations and kept calls, as they sync in. Read-only here:
/// each Mac writes its own. Kept on the phone (protected by its passcode) to read offline.
@MainActor @Observable
final class LibraryStore {
    private(set) var clips: [SyncClip] = []
    private(set) var chats: [SyncChat] = []
    private(set) var meetings: [SyncMeeting] = []

    private static let file = "library.json"
    private struct Saved: Codable {
        var clips: [SyncClip]
        var chats: [SyncChat]
        /// Optional: files saved before meetings synced don't have it.
        var meetings: [SyncMeeting]?
    }

    init() {
        if let saved = LocalFile.load(Saved.self, from: Self.file) {
            clips = saved.clips
            chats = saved.chats
            meetings = saved.meetings ?? []
        }
    }

    func chat(_ id: UUID) -> SyncChat? { chats.first { $0.id == id } }
    func meeting(_ id: UUID) -> SyncMeeting? { meetings.first { $0.id == id } }

    func apply(clips incoming: [SyncClip], chats newChats: [SyncChat], meetings newMeetings: [SyncMeeting] = [],
               deleted: [(SyncKind, String)]) {
        // Merged into copies and set once each: one pass, and one change for the views to redraw on
        // (a full sync brings hundreds of clips at a time).
        let gone = { (kind: SyncKind) in Set(deleted.filter { $0.0 == kind }.map(\.1)) }
        let goneClips = gone(.clip), goneChats = gone(.chat), goneMeetings = gone(.meeting)
        if !incoming.isEmpty || !goneClips.isEmpty {
            clips = Self.merge(clips, incoming, gone: goneClips).sorted { $0.date > $1.date }
        }
        if !newChats.isEmpty || !goneChats.isEmpty {
            chats = Self.merge(chats, newChats, gone: goneChats).sorted { $0.updated > $1.updated }
        }
        if !newMeetings.isEmpty || !goneMeetings.isEmpty {
            meetings = Self.merge(meetings, newMeetings, gone: goneMeetings).sorted { $0.started > $1.started }
        }
        LocalFile.saveInBackground(Saved(clips: clips, chats: chats, meetings: meetings), to: Self.file)
    }

    /// `old` with `new` in place of any of the same id, less those deleted.
    private static func merge<T: Syncable & Identifiable>(_ old: [T], _ new: [T], gone: Set<String>) -> [T] {
        // The last of any sent twice in one batch.
        var latest: [T.ID: T] = [:]
        for item in new { latest[item.id] = item }
        return old.filter { latest[$0.id] == nil && !gone.contains($0.syncID) } + latest.values.filter { !gone.contains($0.syncID) }
    }

    #if DEBUG
    func showDemo(clips: [SyncClip], chats: [SyncChat], meetings: [SyncMeeting] = []) {
        self.clips = clips
        self.chats = chats
        self.meetings = meetings
    }
    #endif
}
