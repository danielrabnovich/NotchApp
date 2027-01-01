import Foundation
import NotchKit
import Testing
@testable import NotchApp

/// A chat is Search kept going: whatever the bar would do with some words, the chat window does too.
@MainActor @Suite(.serialized) struct ChatParityTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
    private let bar = SearchSuggestions.shared, chat = SearchSuggestions.chat, store = ChatStore.shared

    init() { LiveCards.shared.loadNow(from: Self.root.appendingPathComponent("Resources/Places.tsv")) }

    /// Sends something and waits for the reply. Commands are only logged.
    private func say(_ text: String, _ way: ChatStore.Message.Way = .typed) async -> ChatStore.Message? {
        UserDefaults.standard.set(true, forKey: "debugDryRun")
        defer { UserDefaults.standard.removeObject(forKey: "debugDryRun") }
        store.send(text, way)
        for _ in 0..<200 where store.isRunning || store.unkept { try? await Task.sleep(for: .milliseconds(20)) }
        return store.messages.last
    }

    /// Words that ought to come to the same thing in both, of every kind the bar has.
    static let asked = ["22*300", "=24/7", "24/7", "(22+8)*15", "240 + 15%", "5 ft 11 in in cm", "how far is tokyo from paris", "what time is it in tokyo", "$184 dinner, 4 people, 20% tip",
                        "days until christmas", "flip a coin", "roll 2d6", "battery", "moon", "y = sin(x)", "2x + 3 = 11", "timer 10m", "volume 40", "note buy milk", "task call sam", "mute",
                        "open safari", "safari", "turn off haptics", "settings glances", "shortcut", "/", "help", "define serendipity", "red pandas", "how do magnets work", "search the web for red pandas",
                        "ask guide to open system settings", "weather in paris", "what's on tomorrow", "find the invoice from march", "float note", "remind me to call sam at 5", "24 in hex", "#ff6a3d", "chmod 755", "http 404", "sha256 hello", "base64 hello", "10.0.0.0/22", "0 9 * * 1-5", "regex a+ in banana", "camel case user id", "#777 on white", "ease-in-out", "unicode é", "1789583400", "{\"a\": 1}", "this month", "dev tools", "lorem"]

    /// Each row of the bar's is over the chat's field too, or is what sending does.
    @Test func everythingTheBarOffers() async throws {
        try await appsLoaded()
        defer { bar.clear(); chat.clear() }
        var lost: [String] = []
        for q in Self.asked + (try SearchStressTests.sets.flatMap(SearchStressTests.cases)).map(\.q) {
            bar.update(q)
            chat.update(q)
            // Once more, for a card that says what's true this second (the space left on a disk in use).
            if bar.card?.title() != chat.card?.title() { bar.update(q); chat.update(q) }
            if bar.card?.title() != chat.card?.title() { lost.append("\(q): the card") }
            let long = q.split(separator: " ").count > 4
            for (i, row) in bar.items.enumerated() where !chat.items.contains(where: { $0.id == row.id }) {
                switch row {
                case .plan, .send, .search, .followUp: break
                case .command, .app, .file: if !long || i == 0 && chat.card == nil && !ChatStore.isDoneAtOnce(q, after: nil) { lost.append("\(q): \(row.id)") }
                case .answer, .doInApp: lost.append("\(q): \(row.id)")
                }
            }
            // What Return does first in the bar, sending does.
            switch bar.items.first {
            case .answer?: if !ChatStore.isDoneAtOnce(q, after: nil) { lost.append("\(q): not answered when sent") }
            case .command(let c)?: if chat.current != .command(c), !ChatStore.isDoneAtOnce(q, after: nil), !long { lost.append("\(q): \(c.title) not done on Return") }
            default: break
            }
            await Task.yield()
        }
        lost.forEach { print("PARITY \($0)") }
        #expect(lost.isEmpty, "\(lost.prefix(12))")
    }

    @Test func sumsAreAnsweredWithNoModel() async {
        store.newChat()
        defer { store.newChat() }
        for (q, title) in [("22*300", "6,600"), ("=24/7", "3.4286"), ("how many km in 5 miles", "8.05 km"), ("15% of 240", "36")] {
            let reply = await say(q)
            #expect(reply?.job?.card?.title == title, "\(q): \(reply?.text ?? "nothing")")
            #expect(reply?.text.hasPrefix(title) == true && reply?.state == .done && reply?.by == nil)
        }
        // All in the one conversation, each under its question.
        #expect(store.messages.count == 8)
        #expect(store.messages.map(\.text)[0] == "22*300")
    }

    /// The cards that aren't dots are replies too, and what they're given is looked after.
    @Test func developersCards() async throws {
        store.newChat()
        defer { store.newChat(); chat.clear() }
        for (q, title) in [("chmod 755", "rwxr-xr-x"), ("http 404", "Not Found"), ("#ff6a3d", "rgb(255, 106, 61)"), ("0 9 * * 1-5", nil), ("this month", nil)] as [(String, String?)] {
            let card = await say(q)?.job?.card
            #expect(card?.face != nil && (title == nil || card?.title == title), "\(q): \(card?.title ?? "nothing")")
        }
        // A new one each time it's asked for, and the one that was showing.
        chat.update("uuid")
        let shown = chat.card?.title()
        let first = await say("uuid")?.job?.card?.title
        #expect(first != nil && first == shown)
        chat.update("u"); chat.update("uuid")
        #expect(await say("uuid")?.job?.card?.title != first)
        // A password is on the card, and not in what's kept or told to a model.
        let reply = await say("password 24")
        let password = try #require(reply?.job?.card?.title)
        #expect(password.count == 24 && reply?.text.contains(password) == false)
        let kept = try JSONEncoder().encode(store.history)
        #expect(!String(decoding: kept, as: UTF8.self).contains(password))
        #expect(ChatStore.unsigned("is eyJhbGc.eyJzdWI.c2lnbmF0 ok?") == "is eyJhbGc.eyJzdWI.(signature left out) ok?")
        // Pasted code in a conversation is for talking about.
        #expect(ChatStore.isDoneAtOnce(#"{"a": 1, "b": 2}"#, after: nil) && !ChatStore.isDoneAtOnce(#"{"a": 1, "b": 2}"#, after: "Show me the file."))
        #expect(!ChatStore.isDoneAtOnce("define that", after: "It’s an ephemeral port."))
    }

    @Test func theSameCoin() async {
        store.newChat()
        defer { store.newChat(); chat.clear() }
        for _ in 0..<6 {
            chat.update("flip a coin")
            let shown = chat.card?.title()
            #expect(await say("flip a coin")?.job?.card?.title == shown)
        }
    }

    @Test func aConversationStaysOne() {
        let asked = "Sorry to hear that. When did you buy it?", told = "It lasts about a year."
        for q in ["3 weeks ago", "battery"] { #expect(!ChatStore.isDoneAtOnce(q, after: asked), "\(q)") }
        for q in ["22*300", "timer 10m", "open safari", "how far is tokyo from paris"] {
            #expect(ChatStore.isDoneAtOnce(q, after: told), "\(q)")
            #expect(ChatStore.isDoneAtOnce(q, after: asked), "\(q)")
        }
        for q in ["thanks", "why?", "make it shorter", "translate that to french", "open the second one", "buy these parts", "the first one", "yes", "search the web for that", "2", "and 2027?"] {
            #expect(!ChatStore.isDoneAtOnce(q, after: told), "\(q)")
        }
        // Return sends these; nothing over the field takes it.
        defer { chat.clear() }
        for q in ["thanks", "why?", "make it shorter", "the second one", "3 weeks ago", "menu ideas for saturday please"] {
            chat.update(q, after: asked)
            #expect(chat.selected == -1, "\(q): \(chat.items.first?.id ?? "")")
        }
        chat.update("3 weeks ago", after: asked)
        #expect(chat.card == nil)
    }

    @Test func rowsAreGoneUpTo() {
        defer { chat.clear() }
        chat.update("safari")
        #expect(chat.selected == -1)
        let n = chat.items.count
        guard n > 1 else { return }
        chat.move(1)
        #expect(chat.selected == -1)
        chat.move(-1)
        #expect(chat.selected == n - 1)
        chat.move(1)
        #expect(chat.selected == -1)
        for _ in 0..<n + 3 { chat.move(-1) }
        #expect(chat.selected == 0)
    }

    @Test func aPickedRowIsTheReply() async {
        store.newChat()
        defer { store.newChat() }
        let mute = CommandParser.parse("mute").first
        guard let mute else { Issue.record("no command"); return }
        let reply = await say("mu", .command(mute))
        #expect(reply?.job?.ranTitle == mute.title)
        #expect(store.messages.map(\.text) == ["mu", "Done: \(mute.title)"])
    }

    /// A new chat the instant a reply is done, before it's been kept.
    @Test func aNewChatRightAfterAReplyLosesNothing() async {
        for n in 1...20 {
            store.newChat()
            store.send("\(n) + 1000 + 1")
            while store.isRunning { await Task.yield() }
            store.newChat()
            let saved = store.history.first { $0.title == "\(n) + 1000 + 1" }
            #expect(saved != nil)
            if let saved { store.delete(saved) }
        }
    }

    /// Kept with the chat, and a card from some later version only costs the picture.
    @Test func cardsComeBack() async throws {
        store.newChat()
        _ = await say("15 + 27 + 3 + 40 + 8")
        let card = store.messages.last?.job?.card
        #expect(card?.title == "93")
        guard let saved = store.history.first(where: { $0.title == "15 + 27 + 3 + 40 + 8" }) else { Issue.record("not kept"); return }
        var read = try JSONDecoder().decode(ChatStore.Saved.self, from: JSONEncoder().encode(saved))
        store.newChat()
        store.open(read)
        #expect(store.messages.last?.job?.card == card)
        read.lines[1].card = Data("{\"picture\":{\"hologram\":{}}}".utf8)
        store.newChat()
        store.open(read)
        #expect(store.messages.last?.job == nil && store.messages.last?.text.hasPrefix("93") == true)
        // Chats kept before there were cards.
        let old = #"{"id":"6F0B1B0E-55C1-4D0B-9A55-0D6C2C7E8B11","title":"a","updated":1,"lines":[{"user":true,"text":"a","sources":[]},{"user":false,"text":"b","sources":[]}]}"#
        #expect(try JSONDecoder().decode(ChatStore.Saved.self, from: Data(old.utf8)).lines.count == 2)
        store.newChat()
        store.delete(saved)
    }

    /// Every kind of picture goes to the file and back.
    @Test func everyCardKeeps() throws {
        for q in Self.asked + ["sos in morse", "13 in binary", "sunrise in paris", "best time to go to bed", "100 / 3", "66 - 100", "week number"] {
            guard let card = LiveCards.shared.read(q)?.settled() else { continue }
            #expect(try JSONDecoder().decode(DrawnCard.self, from: JSONEncoder().encode(card)) == card, "\(q)")
        }
    }

    @Test func emojiNames() {
        for (draft, name) in [("well done :tad", "tad"), (":he", "he"), ("a\n:smile", "smile")] { #expect(ChatView.emojiName(draft) == name, "\(draft)") }
        for draft in [":", ":)", ":D", "at 5:30", "note:this", "http://x", "fix this: him", "see :12", "a :smile b", ""] { #expect(ChatView.emojiName(draft) == nil, "\(draft)") }
    }
}
