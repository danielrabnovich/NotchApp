import CoreML
import CreateML
import Foundation
import NaturalLanguage
import TabularData
import NotchKit

/// What Search has learned from where the person sent searches it routed elsewhere: the row under an
/// answer ("In your calendar · …") or "Search the web instead". Two uses:
///
/// - At once: the same search (LearnedRoutes.same) goes where it was sent last time.
/// - Over time: the route classifier is retrained on this Mac with them, beside its own training
///   questions, so searches *like* them go there too. The retrained model is kept in memory only
///   (made again at launch from the sealed corrections), and it's used only when it does at least as
///   well as the built-in one on the routing benchmark, so a few odd corrections can't make it worse.
///
/// The corrections are sealed by DataVault in Application Support; Settings › Search forgets them.
@MainActor
final class RoutingMemory: ObservableObject {
    static let shared = RoutingMemory()

    @Published private(set) var learned: [LearnedRoute] = []
    /// The classifier retrained with the corrections, when it beat (or matched) the built-in one.
    private(set) var personalModel: NLModel?
    @Published private(set) var lastTraining: String?

    private var loaded = false
    private var retrain: Task<Void, Never>?
    nonisolated static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NotchApp/SearchRouting.json")

    /// Corrections before the classifier is retrained with them (each later one retrains again).
    static let retrainAfter = 3

    func start() {
        DataVault.whenReady { [weak self] in
            guard let self, !self.loaded else { return }
            let saved = SavedData.list(LearnedRoute.self, at: Self.url, sealed: true, name: "Search corrections")
            self.loaded = saved.canSave
            self.learned = saved.items
            if saved.lost, saved.canSave { self.save() }
            if self.learned.count >= Self.retrainAfter { self.scheduleRetrain(after: 20) }
        }
    }

    /// Where `query` was sent last time, if it was sent somewhere by hand.
    func route(for query: String) -> AssistantStore.Route? {
        LearnedRoutes.route(for: query, in: learned).flatMap(AssistantStore.Route.init(rawValue:))
    }

    /// The person sent `query` to `to` after Search had picked `from`.
    func record(_ query: String, from: AssistantStore.Route?, to: AssistantStore.Route) {
        guard loaded, from != to, Self.learnable.contains(to) else { return }
        learned = LearnedRoutes.adding(query, route: to.rawValue, from: from?.rawValue, to: learned)
        save()
        DebugHooks.log("RoutingMemory: \(query) → \(to.rawValue) (was \(from?.rawValue ?? "-")); \(learned.count) kept")
        if learned.count >= Self.retrainAfter { scheduleRetrain(after: 10) }
    }

    func forget() {
        retrain?.cancel()
        learned = []
        personalModel = nil
        lastTraining = nil
        try? FileManager.default.removeItem(at: Self.url)
    }

    /// Routes the classifier knows (its labels); others (GitHub, Recall…) are found by their own words.
    static let learnable: Set<AssistantStore.Route> = [.web, .weather, .files, .actions, .calendar, .notes, .screen, .help]

    private func save() {
        guard let data = try? JSONEncoder().encode(learned) else { return }
        DataVault.write(data, to: Self.url)
    }

    // MARK: Retraining

    private func scheduleRetrain(after seconds: Double) {
        retrain?.cancel()
        let corrections = learned
        retrain = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .utility) { Self.train(with: corrections) }.value
            guard !Task.isCancelled, let self else { return }
            self.personalModel = result.model
            self.lastTraining = result.note
            DebugHooks.log("RoutingMemory: \(result.note)")
        }
    }

    /// The classifier trained on its own questions plus the corrections (each counted three times,
    /// labelled web_known for the web: the needs-web score keeps coming from the built-in model),
    /// kept only if it routes the benchmark at least as well as the built-in one.
    nonisolated static func train(with corrections: [LearnedRoute]) -> (model: NLModel?, note: String) {
        guard let base = rows("RouterTraining"), let bench = rows("RouterBench"),
              let builtIn = Bundle.main.url(forResource: "RouterModel", withExtension: "mlmodelc").flatMap({ try? NLModel(contentsOf: $0) }) else {
            return (nil, "retraining skipped: the training questions aren't in this build")
        }
        var texts = base.compactMap { $0["q"] as? String }.map { $0.lowercased() }
        var labels = base.compactMap { $0["label"] as? String }
        for c in corrections {
            for _ in 0..<3 {
                texts.append(c.query.lowercased())
                labels.append(c.route == "web" ? "web_known" : c.route)
            }
        }
        let started = Date()
        do {
            var table = DataFrame()
            table.append(column: Column(name: "text", contents: texts))
            table.append(column: Column(name: "label", contents: labels))
            let params = MLTextClassifier.ModelParameters(validation: .none, algorithm: .maxEnt(revision: 1), language: .english)
            let classifier = try MLTextClassifier(trainingData: table, textColumn: "text", labelColumn: "label", parameters: params)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchApp-routing-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let raw = folder.appendingPathComponent("Personal.mlmodel")
            try classifier.write(to: raw)
            let compiled = try MLModel.compileModel(at: raw)
            defer { try? FileManager.default.removeItem(at: compiled) }
            // NLModel reads the model into memory, so the files can go at once.
            let personal = try NLModel(contentsOf: compiled)
            let (mine, theirs) = (score(personal, bench), score(builtIn, bench))
            let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
            guard mine >= theirs else {
                return (nil, "retrained with \(corrections.count) corrections in \(seconds)s but kept the built-in model (benchmark \(mine) vs \(theirs))")
            }
            return (personal, "retrained with \(corrections.count) corrections in \(seconds)s (benchmark \(mine) vs built-in \(theirs))")
        } catch {
            return (nil, "retraining failed: \(error.localizedDescription)")
        }
    }

    /// Benchmark questions the model routes right with confidence at the classifier's threshold.
    nonisolated private static func score(_ model: NLModel, _ bench: [[String: Any]]) -> Int {
        bench.filter { row in
            guard let q = row["q"] as? String, let want = row["route"] as? String,
                  let guess = RouteClassifier.guess(q, model: model) else { return false }
            return guess.route.rawValue == want && guess.confidence >= RouteClassifier.threshold
        }.count
    }

    nonisolated private static func rows(_ name: String) -> [[String: Any]]? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "jsonl"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
}
