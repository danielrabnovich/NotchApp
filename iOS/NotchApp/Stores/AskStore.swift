import Foundation
import NotchSync
import Observation

/// Conversations with the Mac: what you asked from the phone and what the Mac answered, kept on
/// the phone (the Mac only keeps its recent replies).
@MainActor @Observable
final class AskStore {
    struct Conversation: Identifiable, Equatable {
        let id: UUID
        var exchanges: [Exchange]
        var title: String { exchanges.first?.request.text ?? "" }
        var updated: Date { exchanges.last.map { $0.reply?.modified ?? $0.request.created } ?? .distantPast }
        var isWorking: Bool { exchanges.contains { $0.reply?.state == .working || $0.reply == nil } }
    }

    struct Exchange: Identifiable, Equatable {
        var request: SyncRequest
        var reply: SyncReply?
        var id: UUID { request.id }
    }

    private(set) var requests: [UUID: SyncRequest] = [:]
    private(set) var replies: [UUID: SyncReply] = [:]
    @ObservationIgnored var onSend: (SyncItemID) -> Void = { _ in }

    private static let file = "asks.json"
    private struct Saved: Codable { var requests: [SyncRequest]; var replies: [SyncReply] }

    init() {
        if let saved = LocalFile.load(Saved.self, from: Self.file) {
            requests = Dictionary(uniqueKeysWithValues: saved.requests.map { ($0.id, $0) })
            replies = Dictionary(uniqueKeysWithValues: saved.replies.map { ($0.id, $0) })
        }
    }

    var conversations: [Conversation] {
        // Answers to Guide's steps travel as requests, but aren't exchanges of their own.
        Dictionary(grouping: requests.values.filter { !$0.isBackstage }, by: \.conversation).map { id, requests in
            Conversation(id: id, exchanges: requests.sorted { $0.created < $1.created }.map { Exchange(request: $0, reply: replies[$0.id]) })
        }
        .sorted { $0.updated > $1.updated }
    }

    func conversation(_ id: UUID) -> Conversation? { conversations.first { $0.id == id } }

    /// Something asked in the last three minutes that the Mac hasn't finished answering.
    var isWaiting: Bool {
        let recent = Date().addingTimeInterval(-180)
        return hasLiveGuide || requests.values.contains {
            !$0.isBackstage && $0.created > recent && (replies[$0.id] == nil || replies[$0.id]?.state == .working)
        }
    }

    /// A Guide run that's still going (heard from in the last 20 minutes).
    var hasLiveGuide: Bool {
        let recent = Date().addingTimeInterval(-20 * 60)
        return replies.values.contains { $0.guide != nil && $0.state == .working && $0.modified > recent }
            || requests.values.contains { $0.mode == .guide && replies[$0.id] == nil && $0.created > Date().addingTimeInterval(-180) }
    }

    /// Answers a Guide step: sent in the run's conversation, for the Mac to pick up. With `send`
    /// off the caller sends it (a notification's button, which has to wait until it's out).
    @discardableResult
    func answerGuide(_ run: SyncRequest, step: Int, _ decision: GuideAnswer.Decision, text: String? = nil,
                     point: CGPoint? = nil, send: Bool = true) -> SyncItemID {
        let answer = GuideAnswer(run: run.id, step: step, decision: decision, text: text, point: point.map { [$0.x, $0.y] })
        let request = SyncRequest(conversation: run.conversation, mode: .command, text: answer.json, command: .guideAnswer)
        requests[request.id] = request
        save()
        let item = SyncItemID(.request, request.syncID)
        if send { onSend(item) }
        return item
    }

    /// The last step of a run answered from this phone (in the app or from a notification), so
    /// neither offers it again while the Mac gets to it.
    func answeredStep(_ run: UUID) -> Int? {
        requests.values.lazy
            .filter { $0.command == .guideAnswer }
            .compactMap { GuideAnswer.from($0.text) }
            .filter { $0.run == run }
            .map(\.step).max()
    }

    /// Asks the Mac; the answer arrives as the Mac writes it.
    @discardableResult
    func send(_ text: String, mode: SyncRequest.Mode, in conversation: UUID? = nil) -> UUID {
        let request = SyncRequest(conversation: conversation ?? UUID(), mode: mode, text: text)
        requests[request.id] = request
        save()
        onSend(SyncItemID(.request, request.syncID))
        return request.conversation
    }

    func command(_ command: SyncRequest.Command, label: String) -> UUID {
        let request = SyncRequest(conversation: Self.commands, mode: .command, text: label, command: command)
        requests[request.id] = request
        save()
        onSend(SyncItemID(.request, request.syncID))
        return request.id
    }

    /// Asks one Mac to wake (see `SyncRequest.Command.wake`).
    func wake(_ macID: String) {
        let request = SyncRequest(conversation: Self.commands, mode: .command, text: "", command: .wake, macID: macID)
        requests[request.id] = request
        save()
        onSend(SyncItemID(.request, request.syncID))
    }

    /// Commands share one conversation, so they don't crowd the list.
    static let commands = UUID(uuidString: "C0DE0000-0000-4000-8000-000000000001")!

    func delete(_ conversation: UUID) {
        for request in requests.values where request.conversation == conversation {
            requests[request.id] = nil
            replies[request.id] = nil
        }
        save()
    }

    func request(_ id: String) -> SyncRequest? { UUID(uuidString: id).flatMap { requests[$0] } }

    /// From the Mac (or this phone's own requests coming back on another device).
    func store(requests incoming: [SyncRequest], replies answers: [SyncReply]) {
        for request in incoming { requests[request.id] = request }
        for reply in answers { replies[reply.id] = reply }
        save()
    }

    private func save() {
        // The last 200 exchanges.
        let kept = requests.values.sorted { $0.created > $1.created }.prefix(200)
        let ids = Set(kept.map(\.id))
        LocalFile.save(Saved(requests: Array(kept), replies: replies.values.filter { ids.contains($0.id) }), to: Self.file)
    }

    #if DEBUG
    func showDemo(requests: [SyncRequest], replies: [SyncReply]) {
        self.requests = Dictionary(uniqueKeysWithValues: requests.map { ($0.id, $0) })
        self.replies = Dictionary(uniqueKeysWithValues: replies.map { ($0.id, $0) })
    }
    #endif
}
