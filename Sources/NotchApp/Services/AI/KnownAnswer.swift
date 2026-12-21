import Foundation

/// A web-type question answered from what the model already knows, before (and usually instead of)
/// a web search: "is PiB a pebibyte", "what does idempotent mean", "capital of australia". Search
/// asks this only when the route classifier says the question doesn't need the live web, and the
/// model itself says "SEARCH: …" when it isn't sure or the answer may have changed, so the web search
/// runs after all, with the model's query.
///
/// Any model but Apple Intelligence's small one on this Mac. A model running on this Mac (Ollama,
/// llama.cpp, LM Studio) answers in a sentence or two without extra details: on our benchmark Gemma 4
/// 12B got every main answer right but made up some of the details it added around them.
enum KnownAnswer {
    enum Outcome: Equatable { case answer(String), search(String) }

    /// Below this needs-web score (RouteClassifier) the model answers first. On the routing benchmark
    /// questions a model knows scored 0.00–0.23 and ones that need the web 0.84–1.00.
    static let needsWebBelow = 0.4

    /// What to call the model that answered: "Claude", "ChatGPT", or the model's own name.
    @MainActor static var modelName: String {
        let route = AppSettings.shared.route(for: .search)
        switch route.provider {
        case .claudeCode, .anthropic: return "Claude"
        case .codex, .openai: return "ChatGPT"
        case .gemini: return "Gemini"
        default:
            let model = AppSettings.shared.activeModel(for: route.provider)
            return model.isEmpty ? route.provider.shortName : model
        }
    }

    @MainActor static var allowed: Bool { AppSettings.shared.route(for: .search).provider != .apple }

    /// A model on this Mac (Ollama, or an OpenAI- or Anthropic-compatible server at a local address).
    @MainActor static var brief: Bool {
        let s = AppSettings.shared, provider = s.route(for: .search).provider
        if provider == .local { return true }
        guard [.custom, .customAnthropic].contains(provider), let url = URL(string: s.cloudBaseURL(for: provider)) else { return false }
        return CloudLLM.isLocal(url)
    }

    /// - Parameter mustAnswer: there's nothing to search (the web found nothing, or the text to work on
    ///   is in the request): it isn't offered the search.
    static func answer(_ question: String, conversation: String?, mustAnswer: Bool = false,
                       partial: @escaping @Sendable (String) async -> Void) async throws -> Outcome {
        let brief = await brief
        let shape = brief
            ? "answer in one or two plain sentences: just what was asked, no extra facts, no lists."
            : "a direct one-sentence answer first, then, only if useful, up to 3 short \"• \" lines with key details."
        let search = mustAnswer ? "If you aren't sure, say so in a few words; never guess a number, date or name." : """
        If the answer could have changed since you learned it (news, prices, scores, releases, "latest", \
        schedules, opening hours, who holds a job now), depends on where they are, or you aren't sure \
        it's right, reply with exactly "SEARCH: " and a short search-engine query, and nothing else. \
        Never guess a number, date or name you're unsure of: search instead.
        """
        let system = """
        You reply to what someone typed into their Mac's search bar, in the language they typed it in. \
        Today is \(Date().formatted(date: .complete, time: .omitted)).
        - A question: \(shape) Under \(conversation == nil ? (brief ? 50 : 90) : 160) words. \(search)
        - Something to write, rewrite, correct, list, name, code or think through: do it, complete and ready to \
        use, with no preamble. Code goes in a ``` block.
        - A greeting, thanks, a joke or how they feel: reply like a person would, in a sentence or two.
        - Too little to go on: say in one short line what you take it to mean and what they could add.
        You can only write replies here. You can't open, change, send or look at anything: never say you have.
        Plain text, no markdown, no headings.
        """
        let earlier = conversation.map { "Conversation so far:\n\($0)\n\n" } ?? ""
        let text = try await OllamaClient.chatStream(system: system, user: "\(earlier)They typed: \(question.prefix(12_000))") { soFar in
            // Hold back the start until it's clear it isn't "SEARCH: …".
            let head = soFar.trimmingCharacters(in: .whitespacesAndNewlines)
            guard head.count >= 8, !head.uppercased().hasPrefix("SEARCH:") else { return }
            await partial(plain(head))
        }
        if mustAnswer {
            let reply = plain(text.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !reply.isEmpty else { throw OllamaClient.OllamaError(message: await AssistantStore.emptyAnswer) }
            return .answer(reply)
        }
        return outcome(text, question: question)
    }

    /// Asked to write or come up with something: never a web search, whatever model is in use.
    static func composes(_ query: String) -> Bool {
        // "Write down the door code", "write a note to buy milk": kept, not composed.
        if query.range(of: #"^\s*(please\s+)?write\s+(\w+\s+)?(down|note|reminder)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
        return query.lowercased().range(of: #"^\s*(please\s+)?(can you\s+|could you\s+)?(help me\s+)?(write|draft|compose|come up with|brainstorm|rewrite|reword|rephrase|proofread|tell me a (joke|story)|give me (\d+|some|a few|a list of)\s.*\b(names?|ideas?|titles?|taglines?|slogans?|captions?|examples?|synonyms?))\b"#,
                                 options: .regularExpression) != nil
    }

    static func outcome(_ text: String, question: String) -> Outcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .search(question) }
        if trimmed.uppercased().hasPrefix("SEARCH:") {
            let query = trimmed.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: ": \"'\n"))
            return .search(query.isEmpty ? question : String(query.prefix(120)))
        }
        return .answer(plain(trimmed))
    }

    /// Without the markdown the model sometimes adds anyway (the answer shows as plain text):
    /// *italics*, **bold**, `code` and "# " headings.
    static func plain(_ text: String) -> String {
        var out = text.replacingOccurrences(of: #"\*\*([^*\n]+)\*\*"#, with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: #"(?<![\w*])\*([^*\s](?:[^*\n]*[^*\s])?)\*(?![\w*])"#, with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: #"`([^`\n]+)`"#, with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: #"(?m)^#{1,6} +"#, with: "", options: .regularExpression)
        return out
    }
}
