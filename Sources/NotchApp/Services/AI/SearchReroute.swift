import Foundation

/// Sending the last request somewhere else: "actually, use Guide", "try Recall", "search the web
/// instead", or a pick from the Try… menu under a result.
enum SearchReroute: Equatable {
    case route(AssistantStore.Route)
    /// Guide takes it: it can do things on the Mac (files, apps, the browser), asking before what's risky.
    case guide

    var title: String {
        switch self {
        case .guide: "Guide"
        case .route(let route): Self.names[route] ?? route.rawValue.capitalized
        }
    }

    var icon: String {
        switch self {
        case .guide: "cursorarrow.rays"
        case .route(let route): Self.icons[route] ?? "magnifyingglass"
        }
    }

    /// What the menu says it'll do.
    var help: String {
        switch self {
        case .guide: "Guide does it on your Mac, asking before anything risky"
        case .route(.web): "Search the web, with sources"
        case .route(.files): "Look for it in your files"
        case .route(.recall): "Look back through what was on your screen"
        case .route(.notes): "Look in your notes and tasks"
        case .route(.calendar): "Look in your calendar"
        case .route(.actions): "Plan it as actions to review"
        case .route(.screen): "Ask about what's on your screen now"
        case .route(.github): "Look on GitHub"
        case .route(.help): "Ask NotchApp's help"
        case .route(let r): "Ask \(r.rawValue)"
        }
    }

    private static let names: [AssistantStore.Route: String] = [
        .web: "The Web", .files: "My Files", .recall: "Recall", .notes: "Notes", .calendar: "Calendar",
        .actions: "Actions", .screen: "The Screen", .github: "GitHub", .help: "NotchApp Help",
    ]
    private static let icons: [AssistantStore.Route: String] = [
        .web: "globe", .files: "doc", .recall: "clock.arrow.circlepath", .notes: "note.text", .calendar: "calendar",
        .actions: "checklist", .screen: "macwindow", .github: "chevron.left.forwardslash.chevron.right", .help: "questionmark.circle",
    ]

    /// The words for each place, as people say them.
    private static let targets: [(pattern: String, reroute: SearchReroute)] = [
        (#"guide"#, .guide),
        (#"recall|(my )?screen history|what i saw"#, .route(.recall)),
        (#"(the )?web|google|the internet|internet|online"#, .route(.web)),
        (#"(my )?files|finder|spotlight|my mac"#, .route(.files)),
        (#"(my )?notes|my tasks|my to-?dos?"#, .route(.notes)),
        (#"(my )?calendar|my schedule"#, .route(.calendar)),
        (#"actions"#, .route(.actions)),
        (#"(the |my )?screen"#, .route(.screen)),
        (#"github"#, .route(.github)),
    ]

    /// The place a short follow-up sends the last request to, if that's all it says. It needs a word
    /// that says "somewhere else" (actually, instead, try, use, ask, send, let…), so "check my calendar"
    /// on its own stays a new request.
    static func parse(_ text: String) -> SearchReroute? {
        let l = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
        guard l.split(separator: " ").count <= 9 else { return nil }
        let lead = #"^(?:(?:no|nope|nah|hmm|ok|okay)[,.]?\s+)?(?:actually[,.]?\s+)?(?:please\s+)?(?:can you\s+|could you\s+)?"#
        let tail = #"(?:\s+(?:do it|do that|do this|instead|then|please|for (?:it|this|that)|with (?:it|this|that)))*$"#
        let reroute = #"(?:try|use|ask|send (?:it|this|that) to|hand (?:it|this|that)(?: over)? to|give (?:it|this|that) to|go with|switch to|do (?:it|this|that) (?:with|in|using)|let|have)"#
        let search = #"(?:search|check|look (?:in|at|on|through)|go to)"#
        for (pattern, target) in targets {
            let t = "(?:the |my )?(?:\(pattern))"
            // "use guide", "actually, try recall", "let guide do it", "send it to guide"
            if l.range(of: lead + reroute + #"\s+"# + t + tail, options: .regularExpression) != nil { return target }
            // "actually search the web", "no, check recall instead", "search my files instead"
            let marked = l.hasPrefix("actually") || l.hasPrefix("no") || l.hasPrefix("nope") || l.contains("instead")
            if marked, l.range(of: lead + search + #"\s+"# + t + tail, options: .regularExpression) != nil { return target }
            // "guide instead", "actually recall", "actually, guide"
            if l.range(of: #"^(?:(?:no|nope)[,.]?\s+)?(?:actually[,.]?\s+)"# + t + tail, options: .regularExpression) != nil { return target }
            if l.range(of: "^" + t + #"\s+instead$"#, options: .regularExpression) != nil { return target }
        }
        return nil
    }
}
