import Foundation

/// Where a message typed into Search would go, layer by layer, in the order `AssistantStore.run` and
/// its pipeline try them. Reads only (the clipboard too, for a parts list); it runs nothing. For the
/// `routecheck` debug command and the tests.
@MainActor
enum SearchLayers {
    private static func route(of place: SearchReroute) -> String {
        if case .route(let r) = place { r.rawValue } else { "guide" }
    }

    static func layer(for q: String, useAI: Bool) async -> (name: String, detail: String) {
        let (appName, explicit) = AppIndex.stripLaunchPrefix(q)
        let instant = AssistantStore.instantCommands(q)
        if let (place, _) = SearchReroute.directed(q) { return (place.title == "Guide" ? "guide" : route(of: place), "by its place") }
        if explicit, let app = AppIndex.shared.search(appName, limit: 1).first, app.score >= 45 {
            return ("LAUNCH", "\(app.app.name) \(app.score)")
        }
        if instant.count == 1, instant[0].runsWithoutReview { return ("INSTANT", instant[0].title) }
        if let r = PartsShopper.request(from: q) {
            if case .noList = r { return ("PARTS", "no list") } else { return ("PARTS", "list") }
        }
        if RecallSearch.looksLikeRecall(q) {
            let when = RecallSearch.resolveTime(q.lowercased())?.label ?? ""
            return ("recall", when + " apps=" + RecallSearch.apps(in: q.lowercased()).names.joined(separator: ","))
        }
        if AppSettings.shared.screenQuestions, Router.isAboutScreen(q) { return ("screen", "by words") }
        if useAI, Router.givesText(q) { return ("write", "text given") }
        if AppSettings.shared.guideEnabled, RecallSearch.asksToChangeFiles(q) || RecallSearch.asksToOperate(q) || RecallSearch.asksToReadThrough(q) { return ("GUIDE", "") }
        if let dev = DevSearch.route(for: q) { return (dev.rawValue, "") }
        if HelpBrain.isAvailable, Router.isAboutApp(q) { return ("help", "by words") }
        let routed = await Router.route(q, useAI: useAI)
        return (routed.understanding.route.rawValue, "by " + routed.how
                + String(format: " needsWeb %.2f", routed.understanding.needsWeb ?? -1))
    }
}
