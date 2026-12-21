import Foundation
import NaturalLanguage

/// Search's first guess at where a question goes, on this Mac in well under a millisecond: a small
/// word-based classifier (Resources/RouterModel.mlmodelc, trained by scripts/routing/train.swift).
/// When it's sure, Search skips the model's routing call; when it isn't, the model routes as before.
/// It also says how likely a web question needs the live web (news, prices, scores, "latest") rather
/// than what a model already knows.
enum RouteClassifier {
    struct Guess: Sendable {
        let route: AssistantStore.Route
        /// The route's share of the probability, 0–1.
        let confidence: Double
        /// For web questions: how likely the answer needs the live web, 0–1.
        let needsWeb: Double
    }

    /// At or above this, the guess is used. On the benchmark (scripts/routing/bench.jsonl) every
    /// guess this sure was right; below it, the model routes.
    static let threshold = 0.7

    nonisolated(unsafe) static let builtIn: NLModel? = {
        var url = Bundle.main.url(forResource: "RouterModel", withExtension: "mlmodelc")
        #if DEBUG
        // Tests run outside the app's bundle: the same model, from the source tree.
        url = url ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/RouterModel.mlmodelc")
        #endif
        return url.flatMap { try? NLModel(contentsOf: $0) }
    }()

    /// The route from the model retrained with the person's corrections when there is one
    /// (RoutingMemory), the needs-web score always from the built-in model.
    @MainActor
    static func guess(_ query: String) -> Guess? {
        guard let base = builtIn.flatMap({ guess(query, model: $0) }) else { return nil }
        guard let personal = RoutingMemory.shared.personalModel, let mine = guess(query, model: personal) else { return base }
        return Guess(route: mine.route, confidence: mine.confidence, needsWeb: base.needsWeb)
    }

    nonisolated static func guess(_ query: String, model: NLModel) -> Guess? {
        let hypotheses = model.predictedLabelHypotheses(for: query.lowercased(), maximumCount: 20)
        var byRoute: [String: Double] = [:]
        for (label, p) in hypotheses { byRoute[label.hasPrefix("web") ? "web" : label, default: 0] += p }
        guard let best = byRoute.max(by: { $0.value < $1.value }), let route = AssistantStore.Route(rawValue: best.key) else { return nil }
        let fresh = hypotheses["web_fresh"] ?? 0, known = hypotheses["web_known"] ?? 0
        return Guess(route: route, confidence: best.value, needsWeb: fresh / max(fresh + known, 1e-9))
    }

    /// What Search needs to go ahead without the model's routing call, when the guess is sure and the
    /// route needs nothing more from it. Files need the model's keywords, and weather a place and day
    /// that the plain-text reading must find too; those go to the model.
    @MainActor
    static func understanding(_ query: String) -> (Router.Understanding, Guess)? {
        guard let guess = guess(query), guess.confidence >= threshold else { return nil }
        // "How to turn off wifi on iphone", "mute button on zoom not working", "open my resume": the
        // words of an action, but a question or a file. The model tells them apart.
        if guess.route == .actions, Self.asksRatherThanDoes(query) { return nil }
        let l = query.lowercased()
        // "Enable dark mode in slack", "turn off updates on windows 11": somewhere else's switch.
        if guess.route == .actions, l.range(of: #"\b(in|on|for|with|from) (my |the )?"# + Router.elsewhere, options: .regularExpression) != nil { return nil }
        // It has only seen English.
        if !readsAsEnglish(query) { return nil }
        // "Meeting room etiquette", "calendar apps explained": a topic, not theirs.
        if [.calendar, .notes].contains(guess.route), l.range(of: topics, options: .regularExpression) != nil,
           l.range(of: #"\b(my|i|we|our)\b"#, options: .regularExpression) == nil { return nil }
        // "Summarize this week's meetings": "this" is a time, not what's on screen.
        if guess.route == .screen, !Router.isAboutScreen(query),
           l.range(of: #"\bthis\s+(week|weekend|month|year|morning|afternoon|evening|quarter|season|time)"#, options: .regularExpression) != nil { return nil }
        // "Shortcut bar exercise": help only for something asked, or about this app.
        if guess.route == .help, !Router.isAboutApp(query),
           l.range(of: #"\b(how|what|where|why|can|does|is|help|you|setting|settings)\b"#, options: .regularExpression) == nil { return nil }
        // "Where's the setting for night shift on mac": another app's or the system's settings.
        if guess.route == .help, !Router.isAboutApp(query), l.range(of: Router.elsewhere, options: .regularExpression) != nil { return nil }
        // NotchApp's help is asked in help's words ("how do I keep screenshots", "where's the hover delay"):
        // "find the part where the hero dies in endgame" isn't.
        if guess.route == .help, l.range(of: #"\b(you|your|notch|notchapp|settings?|shortcuts?|features?|how (do|can) i|how to|turn (on|off)|enable|disable|where do i|where('s| is)|change|keep|work|glances?|add-?ons?|update)\b"#,
                                         options: .regularExpression) == nil { return nil }
        // "Put my 2pm meeting on thursday", "rename the meeting tomorrow to standup": a change, for actions.
        if guess.route == .calendar, l.range(of: #"^\s*(please\s+)?(put|move|push|pull|rename|cancel|delete|remove|add|schedule|reschedule|change|shift|book|set up|invite)\b"#,
                                             options: .regularExpression) != nil {
            return (Router.Understanding(route: .actions, webQuery: query, plan: .init(), location: nil, dayOffset: 0), guess)
        }
        // Their notes only when the words are about something kept: "the part number for my dishwasher" isn't.
        if guess.route == .notes, l.range(of: #"\b(notes?|noted|jotted|wrote|written|saved|kept|remember|tasks?|to-?dos?|list|code|password|pin)\b"#,
                                          options: .regularExpression) == nil { return nil }
        switch guess.route {
        case .web, .actions, .calendar, .notes, .screen, .help:
            return (Router.Understanding(route: guess.route, webQuery: query, plan: .init(), location: nil, dayOffset: 0), guess)
        case .weather:
            let plain = Router.understandWithoutAI(query)
            return plain.route == .weather ? (plain, guess) : nil
        default:
            return nil
        }
    }

    /// Words that ask about a subject rather than for something to be done.
    private static let topics = #"\b(ideas|tutorial|meaning|tips|vs|facts|explained|lyrics|recipes?|reviews?|salary|etiquette|definition|summary|examples|alternatives)\b"#

    /// False for another alphabet, or a sentence that's clearly in another language.
    static func readsAsEnglish(_ query: String) -> Bool {
        if query.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value > 0x24F }) { return false }
        guard query.split(separator: " ").count >= 3 else { return true }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(query)
        let odds = recognizer.languageHypotheses(withMaximum: 3)
        return (odds[.english] ?? 0) > 0.15 || (odds.values.max() ?? 0) < 0.6
    }

    /// A question, a complaint or a search for something of theirs, though worded like a command.
    static func asksRatherThanDoes(_ query: String) -> Bool {
        let l = query.lowercased().replacingOccurrences(of: "’", with: "'")
        if l.range(of: #"^\s*(how|why|what|where|which|who|is|are|does|did|can i|should i)\b|\bhow (to|do i|do you|can i)\b"#,
                   options: .regularExpression) != nil { return true }
        if l.range(of: #"\b(not working|doesn't work|won't|isn't working|broken)\b"#, options: .regularExpression) != nil
            || l.range(of: topics, options: .regularExpression) != nil { return true }
        // "find my resume", "open my resume": theirs to look up, not something to do.
        return l.range(of: #"^\s*(just\s+)?(find|open|show( me)?|get|where's|wheres)\s+(my|the)\b"#, options: .regularExpression) != nil
    }
}
