import AppKit
import Combine
import Foundation
import NotchSync

/// What NotchApp on iPhone can read of this Mac's history: the clipboard (texts and links, the
/// latest 40) and the chat window's conversations (the latest 30). Through iCloud, end to end
/// encrypted; each has its switch in Settings › Tasks & Notes. Images, files and anything a
/// password manager marks private stay on the Mac (the last never even reach the history).
@MainActor
final class MacLibrary {
    static let shared = MacLibrary()

    private(set) var clips: [String: SyncClip] = [:]
    private(set) var chats: [String: SyncChat] = [:]
    private(set) var meetings: [String: SyncMeeting] = [:]
    private var watching: AnyCancellable?
    private var work: DispatchWorkItem?
    private var appNames: [String: String] = [:]

    var syncIDs: [SyncItemID] {
        clips.keys.map { SyncItemID(.clip, $0) } + chats.keys.map { SyncItemID(.chat, $0) }
            + meetings.keys.map { SyncItemID(.meeting, $0) }
    }

    func value(_ item: SyncItemID) -> (any Syncable)? {
        switch item.kind {
        case .clip: clips[item.id]
        case .chat: chats[item.id]
        case .meeting: meetings[item.id]
        default: nil
        }
    }

    func start() {
        guard watching == nil else { return }
        let s = AppSettings.shared
        watching = Publishers.MergeMany(
            ClipboardHistory.shared.$clips.map { _ in () }.eraseToAnyPublisher(),
            ChatStore.shared.$history.map { _ in () }.eraseToAnyPublisher(),
            s.$iPhoneClipboard.map { _ in () }.eraseToAnyPublisher(),
            s.$iPhoneChats.map { _ in () }.eraseToAnyPublisher(),
            MeetingAssistant.shared.$meetings.map { _ in () }.eraseToAnyPublisher(),
            s.$iPhoneMeetings.map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] in self?.schedule() }
        schedule()
    }

    func stop() {
        watching = nil
        work?.cancel()
        work = nil
    }

    /// At most every two seconds: a burst of copies is one write.
    private func schedule() {
        guard work == nil else { return }
        let next = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.work = nil
                self?.publish()
            }
        }
        work = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: next)
    }

    private func publish() {
        let s = AppSettings.shared
        var changed: [SyncItemID] = [], removed: [SyncItemID] = []

        var nextClips: [String: SyncClip] = [:]
        if s.iPhoneClipboard {
            let recent = ClipboardHistory.shared.clips
                .filter { ($0.kind == .text || $0.kind == .link) && !($0.text ?? "").isEmpty }
                .sorted { $0.date > $1.date }.prefix(40)
            for clip in recent {
                let text = clip.text ?? ""
                var synced = SyncClip(id: clip.id, isLink: clip.kind == .link, text: String(text.prefix(20_000)),
                                      truncated: text.count > 20_000, date: clip.date, pinned: clip.pinned,
                                      app: clip.sourceBundleID.flatMap(appName), macID: MacPresence.macID)
                if let before = clips[synced.syncID], before.sameContent(as: synced) { synced = before }
                else { changed.append(SyncItemID(.clip, synced.syncID)) }
                nextClips[synced.syncID] = synced
            }
        }
        removed += clips.keys.filter { nextClips[$0] == nil }.map { SyncItemID(.clip, $0) }
        clips = nextClips

        var nextChats: [String: SyncChat] = [:]
        if s.iPhoneChats {
            for saved in ChatStore.shared.history.prefix(30) {
                let lines = saved.lines.map { line in
                    SyncChat.Line(user: line.user, text: String(line.text.prefix(8_000)),
                                  sources: line.sources.prefix(8).map { SyncReply.Source(title: $0.title, url: $0.url) })
                }
                var synced = SyncChat(id: saved.id, title: saved.title, updated: saved.updated, lines: Array(lines.suffix(60)),
                                      macID: MacPresence.macID)
                if let before = chats[synced.syncID], before.sameContent(as: synced) { synced = before }
                else { changed.append(SyncItemID(.chat, synced.syncID)) }
                nextChats[synced.syncID] = synced
            }
        }
        removed += chats.keys.filter { nextChats[$0] == nil }.map { SyncItemID(.chat, $0) }
        chats = nextChats

        // Kept calls, the latest 20. Only once a call's over (a meeting in `meetings` is).
        var nextMeetings: [String: SyncMeeting] = [:]
        if s.iPhoneMeetings {
            for meeting in MeetingAssistant.shared.meetings.prefix(20) {
                let transcript = meeting.transcript
                var synced = SyncMeeting(id: meeting.id, title: meeting.title, app: meeting.app, started: meeting.started,
                                         ended: meeting.ended, notes: meeting.notes, actions: meeting.actions,
                                         attendees: meeting.attendees, transcript: String(transcript.prefix(150_000)),
                                         truncated: transcript.count > 150_000, macID: MacPresence.macID)
                if let before = meetings[synced.syncID], before.sameContent(as: synced) { synced = before }
                else { changed.append(SyncItemID(.meeting, synced.syncID)) }
                nextMeetings[synced.syncID] = synced
            }
        }
        removed += meetings.keys.filter { nextMeetings[$0] == nil }.map { SyncItemID(.meeting, $0) }
        meetings = nextMeetings

        MacSync.shared.changed(changed)
        MacSync.shared.deleted(removed)
    }

    private func appName(_ bundleID: String) -> String? {
        if let name = appNames[bundleID] { return name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        appNames[bundleID] = name
        return name
    }
}
