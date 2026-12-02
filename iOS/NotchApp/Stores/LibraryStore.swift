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
        for clip in incoming { clips.removeAll { $0.id == clip.id }; clips.append(clip) }
        for chat in newChats { chats.removeAll { $0.id == chat.id }; chats.append(chat) }
        for meeting in newMeetings { meetings.removeAll { $0.id == meeting.id }; meetings.append(meeting) }
        for (kind, id) in deleted {
            if kind == .clip { clips.removeAll { $0.syncID == id } }
            if kind == .chat { chats.removeAll { $0.syncID == id } }
            if kind == .meeting { meetings.removeAll { $0.syncID == id } }
        }
        clips.sort { $0.date > $1.date }
        chats.sort { $0.updated > $1.updated }
        meetings.sort { $0.started > $1.started }
        LocalFile.save(Saved(clips: clips, chats: chats, meetings: meetings), to: Self.file)
    }

    #if DEBUG
    func showDemo(clips: [SyncClip], chats: [SyncChat], meetings: [SyncMeeting] = []) {
        self.clips = clips
        self.chats = chats
        self.meetings = meetings
    }
    #endif
}
