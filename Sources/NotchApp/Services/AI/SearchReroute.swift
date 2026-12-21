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

    /// The row that sends a request there.
    var asking: String {
        switch self {
        case .guide: "Ask Guide"
        case .route(.web): "Search the Web"
        case .route(.actions): "Do It with Actions"
        case .route(.screen): "Ask About the Screen"
        case .route(.help): "Ask NotchApp Help"
        case .route: "Search \(title)"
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
            // "no, I meant my files", "not the web, my notes", "wrong, it's in Recall"
            let correction = #"^(?:(?:no|nope|nah|wrong|sorry)[,.]?\s+)?(?:i (?:meant|mean|wanted|want)|it's in|its in|look in)\s+(?:in |on |from )?"#
            if l.hasPrefix("look in") == false, l.range(of: correction + t + tail, options: .regularExpression) != nil { return target }
            if l.range(of: #"^(?:no[,.]?\s+)?not (?:the |my |in |on )*[a-z ]{2,16}[,.;]?\s+(?:but |try |use |in |on )?"# + t + tail, options: .regularExpression) != nil,
               l.contains(",") || l.contains(" but ") { return target }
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

    /// The last result was no good, with no word on where else to look: "that's not what I meant",
    /// "wrong", "try something else". The bar then lists every other place it can go.
    static func isComplaint(_ text: String) -> Bool {
        let l = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
        guard l.split(separator: " ").count <= 8 else { return false }
        return l.range(of: #"^(?:(?:no|nope|nah|ugh|hmm|um)[,.]?\s*)?(?:(?:that|this|it)(?:'s| is| was)(?: just)? (?:wrong|incorrect|not (?:it|right|what i (?:meant|mean|asked(?: for)?|wanted|want|said)))|that isn't (?:it|right|what i (?:meant|asked(?: for)?|wanted))|not what i (?:meant|asked(?: for)?|wanted|said)|wrong(?: answer| place| one| thing)?|(?:try|do|look|search) (?:something|somewhere|anywhere) else|try (?:again|another way|a different way|differently)(?: differently)?|you misunderstood(?: me)?|you got it wrong)$"#,
                       options: .regularExpression) != nil
    }

    /// A new request that says where it goes: "search the web for flights", "check my notes for the
    /// wifi password", "ask Guide to open System Settings". The place, and the request without it.
    static func directed(_ text: String) -> (place: SearchReroute, request: String)? {
        let polite = #"^(?:please\s+)?(?:can you\s+|could you\s+)?"#
        // Guide is asked to do things, or asked how.
        let guide = polite + #"(?:(?:ask|tell|have|let|use)\s+guide\s+(?:to\s+|for\s+|about\s+|(?=(?:how|where|what|why|if|whether)\b))|(?:have|let|make)\s+guide\s+(?!(?:do|try|handle|take)\s+(?:it|this|that)\b)|(?:hey\s+)?guide[,:]\s*)(?=\S+\s+\S)"#
        if let r = text.range(of: guide, options: [.regularExpression, .caseInsensitive]) { return (.guide, String(text[r.upperBound...])) }
        for (pattern, target) in targets where target != .guide {
            let look = polite + #"(?:search|check|look|look up|dig|go)\s+(?:in\s+|on\s+|through\s+|around\s+)?(?:all\s+(?:of\s+)?)?(?:the\s+|my\s+)?(?:"#
                + pattern + #")\s+(?:for|about|to find)\s+"#
            if let r = text.range(of: look, options: [.regularExpression, .caseInsensitive]) {
                let rest = String(text[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { return (target, rest) }
            }
        }
        return nil
    }

    /// Words that only make sense after an answer: "what about tomorrow", "and in celsius?", "why?",
    /// "make it shorter". On their own they'd be searched for with nothing to go on.
    static func looksLikeFollowUp(_ text: String) -> Bool {
        let l = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        guard l.split(separator: " ").count <= 14 else { return false }
        return l.range(of: #"^(?:(?:and|but|so|then|also|ok(?:ay)?|hmm)[,]?\s+\S|(?:what|how) about\b|are you sure|really\?|why(?: not| is that| so)?\??$|how so|how come\??$|(?:tell me|say) more|more(?: detail| details| info| about (?:that|it|this))?\??$|go on$|continue$|explain (?:that|it|more|further)|elaborate|(?:make|keep) (?:it|that) \S|(?:shorter|longer|simpler|in english|in plain english)[.!?]*$|(?:which|who|where|when) (?:one|of (?:them|those))\b|what does that mean|what do you mean|(?:translate|rewrite|shorten|summari[sz]e|simplify) (?:it|that)\b)"#,
                       options: .regularExpression) != nil
    }
}
