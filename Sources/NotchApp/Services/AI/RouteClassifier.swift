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
        guard let url = Bundle.main.url(forResource: "RouterModel", withExtension: "mlmodelc") else { return nil }
        return try? NLModel(contentsOf: url)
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
}
