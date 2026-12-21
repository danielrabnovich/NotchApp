import Foundation
import Network

struct WebSource: Identifiable, Equatable, Sendable {
    var id: String { url.absoluteString }
    let title: String
    let url: URL
    let snippet: String
    var host: String { url.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString }
}

/// Answers a question from the web: DuckDuckGo search → read the top pages → summarize locally.
/// Only the search query and page fetches leave the Mac; the model runs on-device.
enum WebSearcher {
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        // In all, too: a page that trickles in would otherwise hold the answer up for as long as it liked.
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept-Language": "en-US,en;q=0.9"]
        return URLSession(configuration: config)
    }()

    /// One search at a time: search engines throttle bursts of requests.
    private actor Gate {
        private var busy = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func enter() async {
            if !busy { busy = true; return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func leave() {
            if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
        }
    }
    private static let gate = Gate()

    /// No search engine had anything for it, none could be reached, or what they had didn't answer it.
    struct NoResults: LocalizedError {
        let offline: Bool
        var unanswered = false
        var message: String {
            offline ? "Couldn’t reach the web. Check your connection and try again."
                : "Couldn’t find anything on the web for this. Try other words, or send it somewhere else."
        }
        var errorDescription: String? { message }
    }

    private static func isOffline() async -> Bool {
        for await path in NWPathMonitor() { return path.status != .satisfied }
        return false
    }

    private static let noAnswer = "NOT IN SOURCES"

    /// The reply that the pages don't have it, as asked for or in a small model's own words.
    static func saysNothing(_ reply: String) -> Bool {
        let start = reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120).lowercased().replacingOccurrences(of: "’", with: "'")
        return start.hasPrefix(noAnswer.lowercased())
            || start.range(of: #"^(unfortunately,? |sorry,? )?(based on )?(none of )?(the |these )?((provided|given|numbered|web|available|search) )*(sources?|results|pages)( provided| given)?,? ((do|does|did)( not|n't)\b|contain no\b|(i|there) (cannot|can't|couldn't|is no|isn't)\b)"#,
                           options: .regularExpression) != nil
    }

    /// `screenContext` is set when the question is about what's on screen (see `ScreenQuestion`).
    /// `conversation`: the chat so far, when the question is a follow-up in one.
    static func answer(_ question: String, searchQuery: String, useAI: Bool = true, screenContext: String? = nil, conversation: String? = nil,
                       progress: @escaping @Sendable (String) async -> Void,
                       partial: @escaping @Sendable (String, [WebSource]) async -> Void) async throws -> (answer: String, sources: [WebSource]) {
        await progress("Searching the web")
        await gate.enter()
        let results = await search(searchQuery)
        await gate.leave()
        DebugHooks.log("Web search '\(searchQuery)': \(results.count) results")
        guard !results.isEmpty else { throw NoResults(offline: await isOffline()) }

        // Without a model there's nothing to summarise with, so return the results as links.
        guard useAI else { return ("", Array(results.prefix(8))) }

        await progress("Reading \(min(3, results.count)) pages")
        let pages = await withTaskGroup(of: (Int, String).self) { group in
            for (i, r) in results.prefix(3).enumerated() {
                group.addTask { (i, (try? await pageText(r.url)) ?? "") }
            }
            var out = [Int: String]()
            for await (i, text) in group { out[i] = text }
            return out
        }

        await progress("Writing an answer")
        var context = ""
        for (i, r) in results.prefix(6).enumerated() {
            context += "[\(i + 1)] \(r.title)\nURL: \(r.url.absoluteString)\nSnippet: \(r.snippet)\n"
            if let text = pages[i], !text.isEmpty { context += "Page text: \(text.prefix(2500))\n" }
            context += "\n"
        }
        let system = """
        You are a concise research assistant. Answer the user's question using ONLY the numbered web sources. \
        Today is \(Date().formatted(date: .complete, time: .omitted)). \
        Start with a one-sentence direct answer. Then, only if useful, add up to 4 short "• " bullet lines with key details. \
        Plain text only: no markdown, no headings, no bold. Under \(conversation == nil ? 110 : 180) words. Cite sources inline like [1] or [2][3]. \
        Answer in the language of the question. When sources disagree or the question is about the latest/most recent thing, trust the newest information \
        relative to today's date. \(screenContext == nil
            ? "If the sources don't answer the question at all, reply with exactly \"\(noAnswer)\" and nothing else."
            : "If the sources don't answer the question, say so briefly.")
        """ + (screenContext == nil ? "" : " The question is about what's on the user's screen, described before the sources; " +
            "use that to understand it. For a quiz or multiple-choice question, start with the right option exactly as " +
            "it appears on screen, letter included (\"B) Seattle Seahawks\"), then the evidence.")
            + (conversation == nil ? "" : " The question follows on from the conversation given before the sources: answer it in that light.")
        let sources = Array(results.prefix(6))
        let screen = screenContext.map { "On the user's screen: \($0)\n\n" } ?? ""
        let earlier = conversation.map { "Conversation so far:\n\($0)\n\n" } ?? ""
        do {
            let text = try await OllamaClient.chatStream(system: system, user: "\(earlier)Question: \(question.prefix(6000))\n\n\(screen)Sources:\n\(context)") { soFar in
                // Held back until it's clear it isn't the "nothing here" reply.
                guard soFar.count > 40, !saysNothing(soFar) else { return }
                await partial(soFar, sources)
            }
            if screenContext == nil, saysNothing(text) { throw NoResults(offline: false, unanswered: true) }
            return (text, sources)
        } catch let none as NoResults {
            throw none
        } catch where !Task.isCancelled {
            // The pages were found: links to them beat an error about the model.
            DebugHooks.log("Web: the model failed (\(error.localizedDescription)); showing links")
            return ("", Array(results.prefix(8)))
        }
    }

    // MARK: - Search

    /// With a Brave Search API key (Settings → Search & Chat), Brave's official API; otherwise
    /// DuckDuckGo's result page, then Bing's. An engine that's throttling answers with pages about one
    /// word of the question (shops for "best", a dictionary for "won"), so results have to be about
    /// it, and the closest ones win. Either can be switched off remotely (RemoteSwitches) if its page
    /// changes and starts returning junk.
    static func search(_ query: String) async -> [WebSource] {
        if let key = APIKeys.braveSearchKey, let results = try? await searchBraveAPI(query, key: key), !results.isEmpty {
            return results
        }
        let engines: [(RemoteSwitches.Feature, (String) async throws -> [WebSource])] = [
            (.duckDuckGoSearch, searchDuckDuckGo), (.bingSearch, searchBing),
        ]
        var best: (results: [WebSource], score: Double) = ([], 0)
        for (feature, engine) in engines where !RemoteSwitches.isOff(feature) {
            guard let results = try? await engine(query), !results.isEmpty else { continue }
            let score = relevance(of: results, to: query)
            if score >= 0.5 { return results }
            if best.results.isEmpty || score > best.score { best = (results, score) }
        }
        return best.results
    }

    /// How much of the question the top results are about, 0 to 1: the share of its words each one
    /// has, averaged. 1 when there are no words to go by.
    static func relevance(of results: [WebSource], to query: String) -> Double {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 })
        }
        let filler: Set = ["the", "and", "for", "who", "what", "when", "where", "why", "how", "does", "did", "are", "was", "this", "that",
                           "with", "from", "right", "now", "year", "today", "latest", "you", "can", "best", "about"]
        let wanted = words(query).subtracting(filler)
        guard !wanted.isEmpty else { return 1 }
        let top = results.prefix(5)
        let shares = top.map { r -> Double in
            let has = words(r.title + " " + r.snippet + " " + r.url.absoluteString)
            return Double(wanted.filter { w in has.contains { $0.hasPrefix(w) || (w.count > 4 && $0.count > 3 && w.hasPrefix($0)) } }.count) / Double(wanted.count)
        }
        return shares.reduce(0, +) / Double(shares.count)
    }

    /// Brave Search's API (api.search.brave.com): the person's own key, under Brave's terms.
    private static func searchBraveAPI(_ query: String, key: String) async throws -> [WebSource] {
        var comps = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: "10")]
        var request = URLRequest(url: comps.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let web = root["web"] as? [String: Any], let items = web["results"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let title = item["title"] as? String, let link = (item["url"] as? String).flatMap(URL.init(string:)) else { return nil }
            let snippet = (item["description"] as? String ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            return WebSource(title: title.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression), url: link, snippet: snippet)
        }
    }

    private static func searchDuckDuckGo(_ query: String) async throws -> [WebSource] {
        var comps = URLComponents(string: "https://html.duckduckgo.com/html/")!
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        let (data, _) = try await session.data(from: comps.url!)
        let html = String(decoding: data, as: UTF8.self)

        // Each organic result: <a ... class="result__a" href="URL">Title</a> … <a class="result__snippet" …>Snippet</a>
        var results: [WebSource] = []
        let blocks = html.components(separatedBy: "class=\"result__a\"").dropFirst()
        for block in blocks {
            guard let href = firstMatch(#"href="([^"]+)""#, in: block),
                  let titleHTML = firstMatch(#">(.*?)</a>"#, in: block),
                  let url = resolve(decodeEntities(href)) else { continue }
            if url.host?.contains("duckduckgo.com") == true { continue } // ads
            let snippet = firstMatch(#"class="result__snippet"[^>]*>(.*?)</a>"#, in: block) ?? ""
            results.append(WebSource(title: clean(titleHTML), url: url, snippet: clean(snippet)))
            if results.count == 8 { break }
        }
        return results
    }

    /// Fallback when DuckDuckGo is throttling. Bing wraps result links in `/ck/a?…&u=a1<base64url>`.
    private static func searchBing(_ query: String) async throws -> [WebSource] {
        var comps = URLComponents(string: "https://www.bing.com/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "setlang", value: "en")]
        let (data, _) = try await session.data(from: comps.url!)
        let html = String(decoding: data, as: UTF8.self)
        var results: [WebSource] = []
        for block in html.components(separatedBy: "<li class=\"b_algo\"").dropFirst() {
            guard let href = firstMatch(#"<h2[^>]*><a[^>]*href="([^"]+)""#, in: block),
                  let titleHTML = firstMatch(#"<h2[^>]*><a[^>]*>(.*?)</a>"#, in: block) else { continue }
            var link = decodeEntities(href)
            if let u = URLComponents(string: link)?.queryItems?.first(where: { $0.name == "u" })?.value, u.hasPrefix("a1") {
                var b64 = String(u.dropFirst(2)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                while b64.count % 4 != 0 { b64 += "=" }
                if let d = Data(base64Encoded: b64), let s = String(data: d, encoding: .utf8) { link = s }
            }
            guard let url = URL(string: link), url.scheme?.hasPrefix("http") == true else { continue }
            let snippet = firstMatch(#"<p[^>]*>(.*?)</p>"#, in: block) ?? ""
            results.append(WebSource(title: clean(titleHTML), url: url, snippet: clean(snippet)))
            if results.count == 8 { break }
        }
        return results
    }

    /// DuckDuckGo sometimes wraps links in a redirect (`/l/?uddg=<encoded>`).
    private static func resolve(_ href: String) -> URL? {
        let full = href.hasPrefix("//") ? "https:" + href : href
        guard let url = URL(string: full) else { return nil }
        if url.path == "/l/", let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "uddg" })?.value {
            return URL(string: target)
        }
        return url.scheme?.hasPrefix("http") == true ? url : nil
    }

    // MARK: - Page text

    /// Search results point anywhere; pages are read only when they're public web pages, never
    /// this Mac, the local network or a non-web scheme (a result can't make NotchApp probe them).
    static func isPublicWebPage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false)?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
              !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal")
            || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") || !host.contains(".") && !host.contains(":") { return false }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            let (a, b) = (parts[0], parts[1])
            if a == 10 || a == 127 || a == 0 || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168) || (a == 100 && (64...127).contains(b)) || a >= 224 { return false }
        }
        if host.contains(":") {   // IPv6 literal
            if host == "::1" || host.hasPrefix("fe80") || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("::ffff") { return false }
        }
        return true
    }

    private static func pageText(_ url: URL) async throws -> String {
        guard isPublicWebPage(url) else { return "" }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode < 400,
              (http.value(forHTTPHeaderField: "Content-Type") ?? "text/html").contains("html") else { return "" }
        var html = String(decoding: data.prefix(600_000), as: UTF8.self)
        for tag in ["script", "style", "noscript", "svg", "nav", "header", "footer", "form"] {
            html = html.replacingOccurrences(of: "<\(tag)[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        return clean(html)
    }

    private static func clean(_ html: String) -> String {
        let noTags = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return decodeEntities(noTags).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func decodeEntities(_ s: String) -> String {
        var out = s
        let named = ["&amp;": "&", "&quot;": "\"", "&#x27;": "'", "&#39;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&#x2F;": "/", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”"]
        for (k, v) in named { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }

    private static func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }
}
