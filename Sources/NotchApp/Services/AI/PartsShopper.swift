import AppKit
import Foundation

/// Buys a bill of materials: finds every part on DigiKey, Mouser and LCSC in a browser window of
/// its own, checks it's the exact part number, picks the fewest sites at the lowest total
/// (shipping counted), puts everything in those carts, and stops there: checking out is theirs.
///
/// Two models share the work. Reading a shop's page (is this the part, what does it cost) is most
/// of it and simple, so it goes to a model on this Mac when one is set up, and what that model
/// reports is checked against the page: the part number and every price must be on it, or the
/// reading is thrown away. Working the pages (quantity, Add to Cart) goes to Guide's model.
///
/// Never clicks anything that checks out, buys or pays, never signs in, never solves a "prove
/// you're human": those come back to the person, and the run waits.
@MainActor
final class PartsShopper: ObservableObject {
    static let shared = PartsShopper()

    // MARK: What's shown

    enum Site: String, CaseIterable, Identifiable, Sendable {
        case digikey, mouser, lcsc
        var id: String { rawValue }

        var name: String {
            switch self {
            case .digikey: "DigiKey"
            case .mouser: "Mouser"
            case .lcsc: "LCSC"
            }
        }

        func search(_ query: String) -> String {
            let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=#"))) ?? query
            switch self {
            case .digikey: return "https://www.digikey.com/en/products/result?keywords=\(q)"
            case .mouser: return "https://www.mouser.com/c/?q=\(q)"
            case .lcsc: return "https://www.lcsc.com/search?q=\(q)"
            }
        }

        var cart: String {
            switch self {
            case .digikey: "https://www.digikey.com/ordering/shoppingcart"
            case .mouser: "https://www.mouser.com/Cart/"
            case .lcsc: "https://www.lcsc.com/cart"
            }
        }

        /// Shipping, roughly (US, standard): what one more site on the order costs, for choosing.
        func shipping(subtotal: Double) -> Double {
            switch self {
            case .digikey: subtotal >= 50 ? 0 : 6.99
            case .mouser: subtotal >= 50 ? 0 : 7.99
            // Their standard line to the US, and a $3 handling fee on small orders (from their cart page).
            case .lcsc: subtotal < 16.29 ? 11.35 : 8.35
            }
        }

        var host: String {
            switch self {
            case .digikey: "digikey.com"
            case .mouser: "mouser.com"
            case .lcsc: "lcsc.com"
            }
        }
    }

    struct Offer: Equatable, Sendable {
        let site: Site
        /// The product's page.
        let url: String
        /// The part number as the site shows it.
        let mpn: String
        let maker: String
        let stock: Int?
        let minimum: Int
        /// (quantity, unit price in dollars), smallest quantity first.
        let breaks: [PriceBreak]
        /// The exact part number was on the page (always, for a part number; not for a description).
        let exact: Bool

        /// The cheapest way to get at least `need`: sometimes the next price break costs less in all.
        func best(for need: Int) -> (qty: Int, total: Double)? {
            guard !breaks.isEmpty else { return nil }
            let floor = max(need, minimum)
            var options = [floor] + breaks.map(\.qty).filter { $0 > floor && $0 <= floor * 10 }
            options = options.filter { stock == nil || $0 <= stock! }
            return options.compactMap { q -> (Int, Double)? in
                guard let unit = breaks.last(where: { $0.qty <= q })?.price else { return nil }
                return (q, Double(q) * unit)
            }.min { $0.1 < $1.1 }
        }
    }

    struct PriceBreak: Equatable, Sendable {
        let qty: Int
        let price: Double
    }

    enum PartState: Equatable {
        case waiting
        case searching
        case priced
        /// On none of the sites (or not in stock).
        case missing
        /// A described part ("10k 0603"): a match to check, not bought until they say so.
        case suggested
        case adding
        case inCart
        /// Added, but the cart didn't show it afterwards.
        case unconfirmed
        case failed(String)
    }

    struct Part: Identifiable, Equatable {
        let id = UUID()
        /// The part number as written in the list, or nil for a part given only by description.
        let mpn: String?
        let about: String
        let qty: Int
        var offers: [Site: Offer] = [:]
        var state: PartState = .waiting
        /// Where it's bought, how many and for how much, once chosen.
        var buy: (site: Site, qty: Int, total: Double)? {
            get { buySite.map { ($0, buyQty, buyTotal) } }
            set { buySite = newValue?.site; buyQty = newValue?.qty ?? 0; buyTotal = newValue?.total ?? 0 }
        }
        private(set) var buySite: Site?
        private(set) var buyQty = 0
        private(set) var buyTotal = 0.0
        /// They OK'd a described part's match.
        var approved = false

        var title: String { mpn ?? about }
        static func == (a: Part, b: Part) -> Bool {
            a.id == b.id && a.offers == b.offers && a.state == b.state && a.buySite == b.buySite && a.buyQty == b.buyQty && a.approved == b.approved
        }
    }

    enum Phase: Equatable {
        case idle
        case reading
        case pricing(done: Int, of: Int)
        case filling(Site)
        /// Waiting on them: a sign-in, a robot check.
        case needsYou(String)
        case ready
        case stopped
        case failed(String)

        var working: Bool {
            switch self {
            case .reading, .pricing, .filling, .needsYou: true
            default: false
            }
        }
    }

    @Published private(set) var parts: [Part] = []
    @Published private(set) var phase: Phase = .idle {
        didSet {
            // Filling a cart clicks and types in the browser: the glow says hands off.
            if case .filling = phase { ControlGlow.shared.set(.parts, true) } else { ControlGlow.shared.set(.parts, false) }
        }
    }
    /// The chosen sites and what each costs: (parts, shipping).
    @Published private(set) var plan: [(site: Site, parts: Double, shipping: Double, count: Int)] = []
    @Published private(set) var browserName = ""
    /// What reads the pages: "Gemma on this Mac" or "Claude".
    @Published private(set) var readerName = ""
    @Published private(set) var status = ""

    private var browser: BrowserDriver?
    /// A product page's price box can come after a long list of related parts (DigiKey's does).
    static let pageLimit = 90_000
    /// Search results that pointed to a product page to read: (part, site, address).
    private var follow: [(UUID, Site, String)] = []
    /// Debug (`partsonly <sites>`): look only at these shops.
    static var onlySites: Set<Site>?
    private var task: Task<Void, Never>?
    private var resumeWaiter: CheckedContinuation<Bool, Never>?

    var total: Double { plan.reduce(0) { $0 + $1.parts + $1.shipping } }

    // MARK: Starting

    enum Request: Equatable {
        case list(String)
        /// "Buy these parts" with no list in it, on the clipboard or in a file.
        case noList
    }

    /// What Search was given, if it's parts to buy: a pasted list, or "buy these parts" (the list
    /// after it, a .csv's path, or what's on the clipboard).
    static func request(from text: String) -> Request? {
        let pasted = BOM.parse(text)
        if pasted.count >= 2, pasted.filter({ $0.mpn != nil }).count >= 2 { return .list(text) }
        // "buy these parts", "order the parts in ~/bom.csv", "price my bom": not "find the part of the
        // movie where…", "parts of speech" or "price of iphone parts".
        let ask = #"^(please\s+)?(buy|order|shop( for)?|get|price|source)\b.{0,40}?\b(parts( list)?|bom|components|bill of materials)\b(?!\s+(of|for)\b)[:\s]*"#
        guard let r = text.range(of: ask, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let rest = String(text[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty, BOM.parse(rest).contains(where: { $0.mpn != nil }) { return .list(rest) }
        // No list in the words: only a request about one ("these parts", "my bom") looks for it elsewhere.
        let aboutAList = #"\b(these|those|this|my|our|the)\s+(\w+\s+)?(parts( list)?|bom|components|bill of materials)\b"#
        guard text.range(of: aboutAList, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        // A file: "buy the parts in ~/Desktop/bom.csv".
        if let path = text.range(of: #"(~|/)[^\s"']+\.(csv|tsv|txt)"#, options: [.regularExpression, .caseInsensitive]) {
            let file = (String(text[path]) as NSString).expandingTildeInPath
            if let contents = try? String(contentsOfFile: file, encoding: .utf8), !BOM.parse(contents).isEmpty { return .list(contents) }
        }
        if let copied = NSPasteboard.general.string(forType: .string), copied.count < 200_000,
           BOM.parse(copied).contains(where: { $0.mpn != nil }) {
            return .list(copied)
        }
        return .noList
    }

    /// Starts on a list (a pasted bill of materials, a CSV's text). False when it has no parts.
    @discardableResult
    func start(_ bom: String) -> Bool {
        stop()
        let lines = BOM.parse(bom)
        parts = lines.map { Part(mpn: $0.mpn, about: $0.about, qty: $0.qty) }
        plan = []
        phase = .reading
        status = "Reading the list"
        task = Task { await self.run(bom, parsed: !lines.isEmpty) }
        return true
    }

    func stop() {
        task?.cancel()
        task = nil
        resumeWaiter?.resume(returning: false)
        resumeWaiter = nil
        if phase.working { phase = .stopped; status = "Stopped" }
    }

    /// They did what was asked (signed in, passed the check): carry on.
    func carryOn() {
        resumeWaiter?.resume(returning: true)
        resumeWaiter = nil
    }

    /// They OK'd the match found for a described part: it's put in the cart.
    func approve(_ id: UUID) {
        guard let i = parts.firstIndex(where: { $0.id == id }), let offer = cheapest(parts[i]) else { return }
        parts[i].approved = true
        parts[i].buy = (offer.site, offer.best(for: parts[i].qty)?.qty ?? parts[i].qty, offer.best(for: parts[i].qty)?.total ?? 0)
        parts[i].state = .priced
        guard !phase.working else { return }
        task = Task {
            await self.fill([parts[i].id])
            if !Task.isCancelled { self.finish() }
        }
    }

    /// The site's cart, in the window.
    func showCart(_ site: Site) {
        Task {
            guard let browser, await browser.exists() else { NSWorkspace.shared.open(URL(string: site.cart)!); return }
            _ = try? await browser.newTab(site.cart)
            await browser.front()
        }
    }

    // MARK: The run

    private func run(_ bom: String, parsed: Bool) async {
        do {
            if !parsed {
                // No columns or part numbers it could read by itself: the model reads the list.
                let lines = try await BOM.parseWithModel(bom)
                guard !Task.isCancelled else { return }
                parts = lines.map { Part(mpn: $0.mpn, about: $0.about, qty: $0.qty) }
            }
            guard !parts.isEmpty else { return fail("That doesn't look like a parts list. Paste it with a part number and quantity on each line.") }
            let reader = await Self.reader()
            readerName = reader.name
            DebugHooks.log("Parts: \(parts.count) parts, pages read by \(reader.name)")

            // The window from last time, if it's still open: no pile of windows.
            let kept: BrowserDriver? = if let b = self.browser, await b.exists() { b } else { nil }
            let browser = try kept ?? BrowserDriver()
            self.browser = browser
            browserName = browser.name
            try await price(with: browser, reader: reader.tool)
            guard !Task.isCancelled else { return }
            choose()
            guard !Task.isCancelled else { return }
            await fill(parts.filter { $0.buy != nil && $0.state == .priced }.map(\.id))
            guard !Task.isCancelled else { return }
            finish()
        } catch is CancellationError {
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        phase = .failed(message)
        status = message
        DebugHooks.log("Parts: failed: \(message)")
    }

    private func finish() {
        phase = .ready
        let inCart = parts.filter { $0.state == .inCart || $0.state == .unconfirmed }.count
        status = inCart == 0 ? "Nothing went in a cart" : "\(inCart) in \(plan.count == 1 ? "the \(plan[0].site.name) cart" : "\(plan.count) carts"): check out when you're ready"
        DebugHooks.log("Parts: \(status)")
        if let first = plan.first { showCart(first.site) }
    }

    // MARK: Pricing

    private func price(with browser: BrowserDriver, reader: AITool) async throws {
        let sites = Site.allCases.filter { Self.onlySites?.contains($0) ?? true }
        phase = .pricing(done: 0, of: parts.count)
        var reading: [Task<Void, Never>] = []
        // A model on this Mac reads one page at a time: it's one GPU, and its context is shared between requests.
        let oneAtATime = reader != .guide
        for (n, part) in parts.enumerated() {
            try Task.checkCancellation()
            try await unlocked()
            status = "Looking up \(part.title) on \(sites.map(\.name).joined(separator: ", "))"
            update(part.id) { $0.state = .searching }
            let query = part.mpn ?? part.about
            if !browser.isOpen {
                try await browser.open(sites.map { $0.search(query) })
            } else {
                for (i, site) in sites.enumerated() { try await browser.go(site.search(query), tab: i + 1) }
            }
            for (i, site) in sites.enumerated() {
                await browser.waitLoaded(tab: i + 1)
                try Task.checkCancellation()
                try await browser.show(tab: i + 1)
                try? await Task.sleep(for: .milliseconds(500))
                var read = await browser.read(limit: Self.pageLimit)
                if read == nil || read!.text.count < 200 {
                    // A window behind others can come back empty: in front, and once more.
                    await browser.front()
                    await browser.waitLoaded(tab: i + 1, timeout: 6)
                    read = await browser.read(limit: Self.pageLimit)
                }
                // A search that goes on to the product's page can be read in between: give it a moment.
                if let mpn = part.mpn {
                    for _ in 0..<3 where read.map({ !PageReader.squash($0.text).contains(PageReader.squash(mpn)) && !$0.isWall }) ?? true {
                        try? await Task.sleep(for: .seconds(2))
                        await browser.waitLoaded(tab: i + 1, timeout: 6)
                        read = await browser.read(limit: Self.pageLimit) ?? read
                    }
                }
                guard var page = read else {
                    DebugHooks.log("Parts: couldn't read \(site.name)'s page")
                    continue
                }
                if page.isWall {
                    page = try await waitForThem(site, browser: browser, tab: i + 1,
                                                 say: "\(site.name) wants to check you're not a robot. Do it in the \(browser.name) window, then press Continue.")
                }
                // Read while the next pages load.
                let id = part.id
                let shown = page
                let before = oneAtATime ? reading.last : nil
                reading.append(Task { [weak self] in
                    await before?.value
                    let r = await PageReader.reading(on: shown, site: site, mpn: part.mpn, about: part.about, tool: reader)
                    await MainActor.run {
                        if let offer = r.offer { self?.update(id) { $0.offers[site] = offer } }
                        if let link = r.follow { self?.follow.append((id, site, link)) }
                    }
                })
            }
            // Keep a few readings going, not a pile.
            while reading.count > 4 { await reading.removeFirst().value }
            phase = .pricing(done: n + 1, of: parts.count)
            if n > 0 { settle(parts[n - 1].id) }
        }
        for r in reading { await r.value }
        // Product pages the search results pointed to, read one at a time.
        let leads = follow
        follow = []
        for (id, site, link) in leads {
            guard let part = parts.first(where: { $0.id == id }), let tab = sites.firstIndex(of: site).map({ $0 + 1 }) else { continue }
            try Task.checkCancellation()
            try await unlocked()
            status = "Reading \(part.title) on \(site.name)"
            try await browser.go(link, tab: tab)
            try await browser.show(tab: tab)
            await browser.waitLoaded(tab: tab)
            try? await Task.sleep(for: .milliseconds(800))
            guard let page = await browser.read(limit: Self.pageLimit), !page.isWall,
                  let offer = await PageReader.reading(on: page, site: site, mpn: part.mpn, about: part.about, tool: reader).offer else { continue }
            update(id) { $0.offers[site] = offer }
        }
        for part in parts { settle(part.id) }
    }

    /// Done looking: priced, missing, or a match to check.
    private func settle(_ id: UUID) {
        update(id) { p in
            guard p.state == .searching || p.state == .waiting || p.state == .missing else { return }
            let any = p.offers.values.contains { $0.best(for: p.qty) != nil }
            p.state = !any ? .missing : p.mpn == nil ? .suggested : .priced
        }
    }

    private func cheapest(_ part: Part) -> Offer? {
        part.offers.values.filter { $0.best(for: part.qty) != nil }.min { $0.best(for: part.qty)!.total < $1.best(for: part.qty)!.total }
    }

    /// The sites to buy from: every set of sites is tried, and the lowest total with shipping wins
    /// (fewer sites when it's within a few cents).
    private func choose() {
        let buyable = parts.filter { $0.state == .priced }
        var best: (sites: [Site], cost: Double, picks: [UUID: (Site, Int, Double)])?
        let all = Site.allCases
        for mask in 1..<(1 << all.count) {
            let sites = all.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            var picks: [UUID: (Site, Int, Double)] = [:]
            var subtotal: [Site: Double] = [:]
            var ok = true
            for part in buyable {
                let options = sites.compactMap { s in part.offers[s]?.best(for: part.qty).map { (s, $0.qty, $0.total) } }
                guard let pick = options.min(by: { $0.2 < $1.2 }) else { ok = false; break }
                picks[part.id] = pick
                subtotal[pick.0, default: 0] += pick.2
            }
            guard ok else { continue }
            // A site nothing comes from isn't in the order.
            let used = sites.filter { subtotal[$0] != nil }
            let cost = used.reduce(0) { $0 + subtotal[$1]! + $1.shipping(subtotal: subtotal[$1]!) }
            if best == nil || cost < best!.cost - 0.05 || (abs(cost - best!.cost) <= 0.05 && used.count < best!.sites.count) {
                best = (used, cost, picks)
            }
        }
        // Parts no single set covers (each on one site only) still get their cheapest site.
        guard let best else {
            for part in buyable { if let o = cheapest(part), let b = o.best(for: part.qty) { update(part.id) { $0.buy = (o.site, b.qty, b.total) } } }
            makePlan()
            return
        }
        for (id, pick) in best.picks { update(id) { $0.buy = (pick.0, pick.1, pick.2) } }
        makePlan()
    }

    private func makePlan() {
        var bySite: [Site: (Double, Int)] = [:]
        for p in parts where p.buySite != nil && (p.state == .priced || p.approved || p.state == .inCart || p.state == .unconfirmed) {
            bySite[p.buySite!, default: (0, 0)].0 += p.buyTotal
            bySite[p.buySite!, default: (0, 0)].1 += 1
        }
        plan = Site.allCases.compactMap { s in bySite[s].map { (s, $0.0, s.shipping(subtotal: $0.0), $0.1) } }
    }

    // MARK: Filling carts

    private func fill(_ ids: [UUID]) async {
        guard let browser else { return }
        makePlan()
        for site in Site.allCases {
            let mine = ids.filter { id in parts.first { $0.id == id }?.buySite == site }
            guard !mine.isEmpty, !Task.isCancelled else { continue }
            phase = .filling(site)
            // What's in the cart already: a part that's there isn't added again.
            status = "Looking at the \(site.name) cart"
            let before = await cart(site, browser: browser) ?? [:]
            for id in mine {
                guard !Task.isCancelled, let part = parts.first(where: { $0.id == id }), let offer = part.offers[site] else { continue }
                let had = before[PageReader.squash(offer.mpn)] ?? 0
                if had >= part.buyQty {
                    DebugHooks.log("Parts: \(site.name) \(offer.mpn): \(had) already in the cart")
                    update(id) { $0.state = .inCart }
                    continue
                }
                let qty = max(part.buyQty - had, offer.minimum)
                update(id) { $0.state = .adding }
                status = "Adding \(qty) × \(offer.mpn) to the \(site.name) cart"
                // The hand stops once it presses Add to Cart; the cart says whether it went in. A shop that's
                // slow to show it would otherwise get a second press (and twice the parts).
                var state = PartState.failed("Couldn't add it")
                for attempt in 0..<2 {
                    let note = attempt == 0 ? nil : "Add to Cart was pressed, but the cart didn't change: the quantity or a required choice may not have been set."
                    guard await CartHand(browser: browser, site: site, offer: offer, qty: qty, owner: self, note: note).run(),
                          !Task.isCancelled else { break }
                    try? await Task.sleep(for: .seconds(2))
                    guard let after = await cart(site, browser: browser) else { state = .unconfirmed; break }
                    if (after[PageReader.squash(offer.mpn)] ?? 0) > had { state = .inCart; break }
                    DebugHooks.log("Parts: \(site.name) \(offer.mpn): not in the cart after try \(attempt + 1)")
                }
                update(id) { $0.state = state }
            }
        }
        makePlan()
    }

    /// The cart as read now, into the log (debug `partscart <site>`).
    func logCart(_ site: Site) async {
        guard let browser, await browser.exists() else { return }
        _ = await cart(site, browser: browser)
    }

    /// How many of each part number the site's cart holds (squashed), from its cart page; nil when it can't be read.
    /// A part that's there with no quantity to read counts as plenty, so it's never added twice.
    private func cart(_ site: Site, browser: BrowserDriver) async -> [String: Int]? {
        do {
            try await browser.go(site.cart, tab: 1)
            try await browser.show(tab: 1)
            await browser.waitLoaded(tab: 1)
        } catch {
            DebugHooks.log("Parts: couldn't open the \(site.name) cart: \(error.localizedDescription)")
            return nil
        }
        try? await Task.sleep(for: .milliseconds(800))
        guard let page = await browser.read(limit: 60_000) else { return nil }
        if page.isWall {
            guard (try? await waitForThem(site, browser: browser, tab: 1,
                                          say: "\(site.name) wants to check you're not a robot. Do it in the \(browser.name) window, then press Continue.")) != nil else { return nil }
            return await cart(site, browser: browser)
        }
        let mpns = parts.compactMap { $0.offers[site]?.mpn }
        let found = PageReader.cart(page.text, mpns: mpns)
        if found.values.contains(Int.max) {
            let lines = page.text.components(separatedBy: "\n")
            for mpn in found.keys where found[mpn] == Int.max {
                if let i = lines.firstIndex(where: { PageReader.squash($0).contains(mpn) }) {
                    DebugHooks.log("Parts: cart around \(mpn): \(lines[i..<min(lines.count, i + 14)].joined(separator: " | "))")
                }
            }
        }
        DebugHooks.log("Parts: \(site.name) cart: \(found.map { "\($0.value)× \($0.key)" }.sorted().joined(separator: ", "))")
        return found
    }

    /// Puts the window in front, says what they need to do, and waits for Continue. The page after.
    fileprivate func waitForThem(_ site: Site, browser: BrowserDriver, tab: Int, say: String) async throws -> BrowserDriver.Page {
        let before = phase
        phase = .needsYou(say)
        status = say
        try? await browser.show(tab: tab)
        await browser.front()
        let go = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in resumeWaiter = c }
        guard go, !Task.isCancelled else { throw CancellationError() }
        phase = before
        await browser.waitLoaded(tab: tab, timeout: 8)
        guard let page = await browser.read(limit: Self.pageLimit) else { throw BrowserDriver.Failure(message: "The \(site.name) page couldn't be read.") }
        return page
    }

    fileprivate func say(_ text: String) { status = text }

    /// Nothing can be read or clicked on a locked Mac: waits for it to be unlocked.
    fileprivate func unlocked() async throws {
        guard GuideRemote.screenLocked else { return }
        let before = phase
        phase = .needsYou("Your Mac is locked. Unlock it and I'll carry on.")
        status = "Waiting for you to unlock your Mac"
        DebugHooks.log("Parts: waiting for the Mac to be unlocked")
        while GuideRemote.screenLocked {
            try await Task.sleep(for: .seconds(2))
        }
        try await Task.sleep(for: .seconds(1))
        phase = before
    }

    private func update(_ id: UUID, _ change: (inout Part) -> Void) {
        guard let i = parts.firstIndex(where: { $0.id == id }) else { return }
        change(&parts[i])
    }

    // MARK: Which model reads

    /// A model on this Mac that's up (Search's or Recall's, when they run here), else Guide's.
    static func reader() async -> (tool: AITool, name: String) {
        let s = AppSettings.shared
        for tool in [AITool.search, .recall, .text] {
            let route = s.route(for: tool)
            guard route.provider != .apple, s.runsOnThisMac(route.provider) else { continue }
            if route.provider == .local {
                let installed = (try? await OllamaClient.installedModels()) ?? []
                let model = route.model.isEmpty ? s.ollamaModel : route.model
                guard installed.contains(where: { $0 == model || $0.hasPrefix(model + ":") }) else { continue }
            } else if let base = URL(string: s.cloudBaseURL(for: route.provider)), UnslothServer.serves(base) {
                // Stopped while unused; the first request starts it.
                guard UnslothServer.shared.canRun else { continue }
            } else if let url = URL(string: s.cloudBaseURL(for: route.provider))?.appendingPathComponent("models") {
                var request = URLRequest(url: url, timeoutInterval: 1.5)
                request.httpMethod = "GET"
                guard let (_, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            }
            let model = route.model.isEmpty ? route.provider.shortTitle : route.model
            return (tool, "\(model) on this Mac")
        }
        return (.guide, s.modelName(for: .guide))
    }
}

// MARK: - The list

/// A bill of materials, read: a spreadsheet's columns when it has a header row, else a part number
/// and a quantity on each line.
enum BOM {
    struct Line: Equatable {
        let mpn: String?
        let about: String
        let qty: Int
    }

    static func parse(_ text: String) -> [Line] {
        let rows = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !rows.isEmpty else { return [] }
        if let table = columns(rows) { return table }
        return rows.compactMap(line)
    }

    /// With a header row: the manufacturer's part number column and the quantity column.
    private static func columns(_ rows: [String]) -> [Line]? {
        for (h, header) in rows.prefix(5).enumerated() {
            let sep: Character = header.contains("\t") ? "\t" : header.filter({ $0 == ";" }).count > header.filter({ $0 == "," }).count ? ";" : ","
            let names = cells(header, sep).map { $0.lowercased() }
            guard names.count >= 2 else { continue }
            func index(_ patterns: [String]) -> Int? {
                for p in patterns { if let i = names.firstIndex(where: { $0.range(of: p, options: .regularExpression) != nil }) { return i } }
                return nil
            }
            let mpn = index([#"^(mfr|mfg|manufacturer)\.?[ _-]*(part|p/?n)"#, #"^mpn"#, #"^part[ _-]*(number|no\.?|#)$"#, #"^part$"#, #"part[ _-]*number"#])
            let qty = index([#"^(qty|quantity|count|amount)"#, #"qty|quantity"#])
            guard let qty, mpn != nil || index([#"desc|value|comment"#]) != nil else { continue }
            let about = index([#"desc"#, #"^value$"#, #"comment"#])
            let maker = index([#"^(mfr|mfg|manufacturer)\.?$"#, #"^manufacturer[ _-]*name"#])
            let lines = rows.dropFirst(h + 1).compactMap { row -> Line? in
                let c = cells(row, sep)
                func at(_ i: Int?) -> String { i.flatMap { $0 < c.count ? c[$0] : nil } ?? "" }
                let n = Int(at(qty).filter(\.isNumber)) ?? 0
                guard n > 0 else { return nil }
                let part = at(mpn).trimmingCharacters(in: .whitespaces)
                let desc = [at(maker), at(about)].filter { !$0.isEmpty }.joined(separator: " ")
                if part.isEmpty, desc.isEmpty { return nil }
                return Line(mpn: part.isEmpty ? nil : part, about: desc.isEmpty ? part : desc, qty: n)
            }
            if !lines.isEmpty { return lines }
        }
        return nil
    }

    /// "10x RC0603FR-0710KL", "RC0603FR-0710KL, 10", "2 ATMEGA328P-AU microcontroller".
    static func line(_ row: String) -> Line? {
        let tokens = row.split(whereSeparator: { " \t,;|".contains($0) }).map(String.init)
        guard !tokens.isEmpty else { return nil }
        var qty: Int?
        var rest: [String] = []
        for t in tokens {
            let bare = t.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "x×*:"))
            if qty == nil, let n = Int(bare), n > 0, n < 1_000_000, t.count <= 8,
               bare.count == t.count || t.lowercased().hasPrefix("x") || t.lowercased().hasSuffix("x") || t.hasSuffix("×") || t.hasPrefix("×") || t.hasSuffix(":") {
                qty = n
                continue
            }
            if t.lowercased() == "x" || t == "×" || t.lowercased() == "pcs" || t.lowercased() == "qty" { continue }
            rest.append(t)
        }
        guard !rest.isEmpty else { return nil }
        let candidates = rest.filter(looksLikePartNumber)
        let mpn = candidates.max { $0.count < $1.count }
        let about = rest.filter { $0 != mpn }.joined(separator: " ")
        // A line with neither (a heading, a note) isn't a part.
        if mpn == nil, rest.count < 2 { return nil }
        return Line(mpn: mpn, about: about.isEmpty ? (mpn ?? "") : about, qty: qty ?? 1)
    }

    /// Letters and digits, long enough, and not a value or a package ("100nF", "0603", "SOT-23").
    static func looksLikePartNumber(_ t: String) -> Bool {
        guard t.count >= 5, t.count <= 40, t.rangeOfCharacter(from: .letters) != nil, t.rangeOfCharacter(from: .decimalDigits) != nil,
              t.range(of: #"^[A-Za-z0-9][A-Za-z0-9\-_/.#+]*$"#, options: .regularExpression) != nil else { return false }
        let value = #"^\d+([.,]\d+)?\s*([pnuµmkKMGR]|meg)?\s*(F|H|Ω|ohms?|V|A|W|Hz|%|mm|ppm|mAh)?$"#
        let package = #"^(SOT|SOIC|SOP|QFN|TSSOP|MSOP|SOD|DO|TO|LQFP|TQFP|QFP|DFN|SMD|SMT|THT|DIP|BGA|X7R|X5R|C0G|NP0|USB|JST|PH|XH)[-\d.]*[A-Z]?$"#
        let rkm = #"^\d+[RKMrkm]\d+$"# // 4k7, 2R2
        return [value, package, rkm].allSatisfy { t.range(of: $0, options: [.regularExpression, .caseInsensitive]) == nil }
    }

    static func cells(_ row: String, _ sep: Character) -> [String] {
        var out: [String] = []
        var cell = ""
        var quoted = false
        for ch in row {
            if ch == "\"" { quoted.toggle(); continue }
            if ch == sep, !quoted { out.append(cell.trimmingCharacters(in: .whitespaces)); cell = ""; continue }
            cell.append(ch)
        }
        out.append(cell.trimmingCharacters(in: .whitespaces))
        return out
    }

    /// A list the rules above couldn't read: the model lists the parts. A part number it gives
    /// that isn't in the list word for word is kept only as a description.
    static func parseWithModel(_ text: String) async throws -> [Line] {
        let system = """
        You read a list of electronic parts to buy. Reply with JSON: {"parts":[{"mpn":"manufacturer part number exactly as written, or empty","about":"short description","qty":1}]}. \
        Copy part numbers character for character. Leave mpn empty when the list only describes the part.
        """
        let reply = try await AITool.$current.withValue(.guide) {
            try await OllamaClient.chat(system: system, user: String(text.prefix(20_000)), json: true)
        }
        guard let data = reply.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["parts"] as? [[String: Any]] else { return [] }
        let squashed = PageReader.squash(text)
        return list.compactMap { p in
            let qty = (p["qty"] as? Int) ?? Int("\(p["qty"] ?? "")") ?? 1
            var mpn = (p["mpn"] as? String)?.trimmingCharacters(in: .whitespaces)
            if let m = mpn, m.isEmpty || !squashed.contains(PageReader.squash(m)) { mpn = nil }
            let about = (p["about"] as? String) ?? mpn ?? ""
            guard mpn != nil || !about.isEmpty else { return nil }
            return Line(mpn: mpn, about: about, qty: max(1, qty))
        }
    }
}

// MARK: - Reading a shop's page

enum PageReader {
    /// Upper-case letters and digits only: how part numbers are compared ("rc0603fr-07 10kl" = "RC0603FR0710KL").
    static func squash(_ s: String) -> String {
        String(s.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The part on this page, as checked: nil when it isn't there, or the reading didn't hold up.
    static func offer(on page: BrowserDriver.Page, site: PartsShopper.Site, mpn: String?, about: String, tool: AITool) async -> PartsShopper.Offer? {
        await reading(on: page, site: site, mpn: mpn, about: about, tool: tool).offer
    }

    /// The offer, or the product page to read instead: a list of search results can show the part with too
    /// little to go on (DigiKey's shows one price).
    static func reading(on page: BrowserDriver.Page, site: PartsShopper.Site, mpn: String?, about: String, tool: AITool) async -> (offer: PartsShopper.Offer?, follow: String?) {
        let pageText = squash(page.text)
        // A part number that isn't on the page anywhere: not found, no model needed.
        if let mpn, !pageText.contains(squash(mpn)) {
            DebugHooks.log("Parts: \(mpn) not on \(site.name)")
            return (nil, nil)
        }
        let system = """
        You read a page from \(site.name), an electronic parts shop: its text, with links as "text <address>". Find the \
        listing for the part asked for and reply with JSON only:
        {"found":true,"mpn":"the manufacturer part number as the page shows it","maker":"manufacturer","url":"the listing's product page address from the links, or empty if this page is that product's page","stock":1234,"minimum":1,"breaks":[[1,0.10],[10,0.028]]}
        breaks: each quantity and its unit price in US dollars, as listed. stock: how many are in stock now (null if not shown, 0 if out of stock). \
        \(mpn != nil ? "found is true only if the page lists exactly this manufacturer part number (a shop's own number or packaging code after it is fine)." : "Pick the cheapest in-stock listing that matches the description.") \
        If it isn't there, reply {"found":false}.
        """
        var reply = ""
        // A model on this Mac has a smaller window than a cloud one; when the page still doesn't fit, less of it.
        for limit in tool == .guide ? [12_000] : [9_000, 4_500] {
            let ask = "Part: \(mpn ?? about)\(mpn != nil && !about.isEmpty && about != mpn ? " (\(about))" : "")\nPage address: \(page.url)\nPage title: \(page.title)\n\nPage text:\n\(focus(page.text, on: mpn, limit: limit))"
            do {
                reply = try await AITool.$current.withValue(tool) { try await OllamaClient.chat(system: system, user: ask, json: true, temperature: 0) }
                break
            } catch {
                DebugHooks.log("Parts: reading \(site.name) failed: \(error.localizedDescription)")
                guard error.localizedDescription.localizedCaseInsensitiveContains("context") else { return (nil, nil) }
            }
        }
        guard !reply.isEmpty else { return (nil, nil) }
        guard let data = reply.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["found"] as? Bool == true else {
            DebugHooks.log("Parts: \(mpn ?? about) not found on \(site.name) (\(reply.prefix(300)))")
            return (nil, nil)
        }
        let shown = (obj["mpn"] as? String) ?? mpn ?? ""
        // The model's part number must be the one asked for (a suffix for packaging is fine), and on the page.
        if let mpn {
            let want = squash(mpn), got = squash(shown)
            guard got.hasPrefix(want) || want.hasPrefix(got) && got.count >= want.count - 1, pageText.contains(got) else {
                DebugHooks.log("Parts: \(site.name) gave \(shown) for \(mpn): thrown away")
                return (nil, nil)
            }
        }
        // Every price must be on the page.
        let onPage = numbers(in: page.text)
        let breaks = ((obj["breaks"] as? [[Any]]) ?? []).compactMap { pair -> PartsShopper.PriceBreak? in
            guard pair.count == 2, let q = number(pair[0]), let p = number(pair[1]), q >= 1, p > 0 else { return nil }
            guard onPage.contains(where: { abs($0 - p) < 0.000_01 }) else { return nil }
            return PartsShopper.PriceBreak(qty: Int(q), price: p)
        }.sorted { $0.qty < $1.qty }
        let link = (obj["url"] as? String) ?? ""
        guard !breaks.isEmpty else {
            if link.contains(site.host), link != page.url, page.text.contains(link) {
                DebugHooks.log("Parts: \(site.name) \(mpn ?? about): no prices to check here, reading its page")
                return (nil, link)
            }
            DebugHooks.log("Parts: \(site.name) prices for \(mpn ?? about) weren't on the page: thrown away (\(String(describing: obj["breaks"] ?? "none").prefix(200)))")
            return (nil, nil)
        }
        let stock = (obj["stock"]).flatMap(number).map(Int.init)
        if stock == 0 {
            DebugHooks.log("Parts: \(site.name) \(shown): out of stock")
            return (nil, nil)
        }
        var url = (obj["url"] as? String) ?? ""
        if url.isEmpty || !(url.contains(site.host)) || !page.text.contains(url) { url = page.url }
        let offer = PartsShopper.Offer(site: site, url: url, mpn: shown, maker: (obj["maker"] as? String) ?? "", stock: stock,
                                       minimum: max(1, (obj["minimum"]).flatMap(number).map(Int.init) ?? breaks[0].qty), breaks: breaks,
                                       exact: mpn != nil)
        DebugHooks.log("Parts: \(site.name) \(shown): \(breaks.map { "\($0.qty)@\($0.price)" }.joined(separator: " ")) stock \(stock.map(String.init) ?? "?")")
        return (offer, nil)
    }

    /// Quantities in a cart page's text: each part number's line, then the first quantity after it
    /// ("[field 100]" or "100"). A part number with no quantity near it is there in some amount: Int.max.
    static func cart(_ text: String, mpns: [String]) -> [String: Int] {
        let lines = text.components(separatedBy: "\n")
        var out: [String: Int] = [:]
        for mpn in Set(mpns.map(squash)) where !mpn.isEmpty {
            // The part number on a line of its own (or nearly, or as a link's text), not inside a long description.
            let at = lines.indices.filter { i in
                let l = squash(lines[i].components(separatedBy: " <http").first ?? lines[i])
                return l.contains(mpn) && l.count <= mpn.count + 12
            }
            guard !at.isEmpty else { continue }
            out[mpn] = Int.max
            // The cart's row is the one with a quantity field after it (a header's mini-cart may come first).
            for i in at {
                if let n = lines[(i + 1)..<min(lines.count, i + 14)].lazy.compactMap(quantityField).first { out[mpn] = n; break }
            }
        }
        return out
    }

    /// "[field 100]", or a bare "100" (LCSC's quantity box reads as its text) → 100. Prices have a $ or a point.
    private static func quantityField(_ line: String) -> Int? {
        var t = line
        if t.hasPrefix("[field "), t.hasSuffix("]") { t = String(t.dropFirst(7).dropLast()) }
        t = t.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 7, t.allSatisfy(\.isNumber) else { return nil }
        return Int(t)
    }

    private static func number(_ v: Any) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")) }
        return nil
    }

    /// Every number with a decimal point on the page ("$0.02800", "1,234.50").
    static func numbers(in text: String) -> [Double] {
        let regex = try! NSRegularExpression(pattern: #"\d[\d,]*\.\d+"#)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).flatMap { Double(text[$0].replacingOccurrences(of: ",", with: "")) }
        }
    }

    /// The part of a long page that matters, so a small model isn't given the whole site: the price
    /// tables first (wherever they are), then the text around the part number.
    static func focus(_ text: String, on mpn: String?, limit: Int = 12_000) -> String {
        guard text.count > limit else { return text }
        let lines = text.components(separatedBy: "\n")
        let want = mpn.map(squash) ?? ""
        let priced = lines.indices.filter { lines[$0].range(of: #"(?i)unit price|in[- ]stock:|price break|^qty\.?$"#, options: .regularExpression) != nil }
        let named = want.isEmpty ? [] : lines.indices.filter { squash(lines[$0]).contains(want) }
        guard !priced.isEmpty || !named.isEmpty else { return String(text.prefix(limit)) }
        var keep = IndexSet()
        var n = 0
        func add(_ range: Range<Int>) {
            for i in range where !keep.contains(i) && n <= limit { keep.insert(i); n += lines[i].count + 1 }
        }
        for i in priced { add(max(0, i - 8)..<min(lines.count, i + 30)) }
        for i in named { add(max(0, i - 25)..<min(lines.count, i + 70)) }
        var out = "", last = -2
        for i in keep {
            if i != last + 1 { out += "…\n" }
            out += lines[i] + "\n"
            last = i
        }
        return out
    }
}

// MARK: - Putting one part in a cart

/// Guide's model working a product page: the quantity, then Add to Cart. Anything that checks out,
/// buys or pays is refused before it's clicked, whatever the model says.
@MainActor
private struct CartHand {
    let browser: BrowserDriver
    let site: PartsShopper.Site
    let offer: PartsShopper.Offer
    let qty: Int
    let owner: PartsShopper
    /// What went wrong on an earlier try, for the model.
    var note: String? = nil

    static let maxSteps = 10

    /// The press that adds (Mouser's is "Buy", which only adds to the cart): after it the cart is checked, not the page.
    static func adds(_ label: String) -> Bool {
        label.range(of: #"add(ed)? to (the |my |your )?(cart|basket|bag|order)|^\s*(add|buy)\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Never pressed: the person checks out.
    static func forbidden(_ label: String) -> Bool {
        label.range(of: #"check ?out|place (your )?order|buy (it )?now|purchase|pay( |$)|payment|submit order|1-click|proceed to|express checkout|apple pay|google pay|paypal|sign ?out|log ?out|delete|remove|empty cart"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }

    func run() async -> Bool {
        do {
            try await browser.go(offer.url, tab: 1)
            try await browser.show(tab: 1)
            await browser.waitLoaded(tab: 1)
        } catch {
            return false
        }
        var log: [String] = note.map { ["Before: \($0)"] } ?? []
        var correction: String?
        var misses = 0
        // Seeing the page makes the difference on shops whose buttons aren't real buttons.
        let vision = await AITool.$current.withValue(.guide) { await OllamaClient.supportsVision(allowCloud: true) }
        for _ in 0..<Self.maxSteps {
            guard !Task.isCancelled, (try? await owner.unlocked()) != nil else { return false }
            await browser.front()
            guard let page = await browser.read(limit: PartsShopper.pageLimit), let scene = try? await GuideScene.capture(picture: vision),
                  scene.pid == browser.pid else {
                misses += 1
                if misses > 2 { return false }
                continue
            }
            if page.isWall {
                guard (try? await owner.waitForThem(site, browser: browser, tab: 1,
                                                    say: "\(site.name) wants to check you're not a robot. Do it in the \(browser.name) window, then press Continue.")) != nil else { return false }
                continue
            }
            let action: GuideAction
            do {
                action = try await decide(page: page, scene: scene, vision: vision && scene.jpeg != nil, log: log, correction: correction)
            } catch {
                return false
            }
            correction = nil
            switch action.kind {
            case .done:
                DebugHooks.log("Parts: \(site.name) \(offer.mpn): done (\(action.say))")
                return true
            case .handoff(let what):
                guard (try? await owner.waitForThem(site, browser: browser, tab: 1, say: what)) != nil else { return false }
                log.append("They did: \(what)")
                continue
            case .click(let id):
                guard let e = scene.elements.first(where: { $0.id == id }) else { correction = "There's no #\(id)."; misses += 1; continue }
                if Self.forbidden(e.label) {
                    correction = "“\(e.label)” is never pressed: only add to the cart. If it's in the cart, say DONE."
                    misses += 1
                    DebugHooks.log("Parts: refused to press “\(e.label)”")
                    continue
                }
                guard let point = await Self.point(e, in: scene) else { correction = "#\(id) isn't there any more. Look again."; misses += 1; continue }
                GuideHands.press(at: point, pid: browser.pid)
                log.append("Pressed “\(e.label)”")
                if Self.adds(e.label) { return true }
            case .clickSpot(let x, let y, let label):
                guard let point = scene.screenPoint(x: x, y: y) else { correction = "That spot isn't in the picture."; misses += 1; continue }
                let under = browser.pid.map { Self.labels(at: point, pid: $0) } ?? []
                if let bad = ([label] + under).first(where: Self.forbidden) {
                    correction = "“\(bad)” is never pressed: only add to the cart. If it's in the cart, say DONE."
                    misses += 1
                    DebugHooks.log("Parts: refused to press “\(bad)”")
                    continue
                }
                GuideHands.press(at: point, pid: browser.pid)
                log.append("Clicked “\(label.isEmpty ? under.first ?? "a spot" : label)”")
                if ([label] + under).contains(where: Self.adds) { return true }
            case .typeSpot(let x, let y, let text):
                guard let point = scene.screenPoint(x: x, y: y) else { correction = "That spot isn't in the picture."; continue }
                guard text.count <= 12, text.allSatisfy({ $0.isNumber }) else { correction = "Only type the quantity, a number."; continue }
                _ = GuideHands.type(text, at: point, pid: browser.pid)
                log.append("Typed \(text) into the field there")
            case .type(let id, let text):
                guard let e = scene.elements.first(where: { $0.id == id }), let point = await Self.point(e, in: scene) else { correction = "There's no #\(id)."; misses += 1; continue }
                guard text.count <= 12, text.allSatisfy({ $0.isNumber }) else { correction = "Only type the quantity, a number."; continue }
                _ = GuideHands.type(text, at: point, pid: browser.pid)
                log.append("Typed \(text) into “\(e.label)”")
            case .key(let combo):
                guard ["return", "enter", "tab", "escape"].contains(combo.lowercased()) else { correction = "Only return, tab or escape."; continue }
                _ = GuideHands.key(combo)
                log.append("Pressed \(combo)")
            case .scroll(let id, let down):
                guard let e = scene.elements.first(where: { $0.id == id }) else { continue }
                GuideHands.scroll(at: CGPoint(x: e.frame.midX, y: e.frame.midY), down: down)
                log.append("Scrolled \(down ? "down" : "up")")
            case .wait:
                log.append("Waited")
                try? await Task.sleep(for: .seconds(2))
            default:
                correction = "Use only CLICK, TYPE, KEY, SCROLL, WAIT, HANDOFF or DONE."
                misses += 1
            }
            if misses > 3 { return false }
            try? await Task.sleep(for: .milliseconds(1400))
        }
        return false
    }

    /// What's at a spot, and what it's inside: a click there presses one of these.
    private static func labels(at point: CGPoint, pid: pid_t) -> [String] {
        guard var node = GuideHands.element(at: point, pid: pid) else { return [] }
        var out: [String] = []
        for _ in 0..<4 {
            for a in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
                if let t: String = AXReader.value(node, a), !t.isEmpty, t.count < 80 { out.append(t) }
            }
            guard let parent: AXUIElement = AXReader.value(node, kAXParentAttribute) else { break }
            node = parent
        }
        return out
    }

    /// Where a control is now: the page may have moved while the model was choosing.
    private static func point(_ e: ScreenElement, in scene: GuideScene) async -> CGPoint? {
        guard let pid = scene.pid,
              let f = await GuideSight.find(e, only: GuideSight.isOnly(e, in: scene.elements), pid: pid, on: scene.display) else { return nil }
        return CGPoint(x: f.midX, y: f.midY)
    }

    private func decide(page: BrowserDriver.Page, scene: GuideScene, vision: Bool, log: [String], correction: String?) async throws -> GuideAction {
        let system = """
        You work a page in \(site.name)'s shop in the user's browser, to put one part in the cart. Each turn you get the page's text, \
        \(vision ? "a picture of the screen, " : "")the controls on screen (numbered) and the steps so far. Reply with one short sentence, then exactly one tag on its own line:
        [TYPE:#12:25] click into field 12 and type the quantity
        [CLICK:#12] press control 12
        \(vision ? "[CLICK:x,y:label] click a spot in the picture, in its pixels, for a button that isn't in the list (shops often draw theirs)\n[TYPE:x,y:25] click a field at a spot in the picture and type the quantity\n" : "")
        [KEY:return] press return (or tab, escape)
        [SCROLL:#12:down] scroll the area control 12 is in
        [WAIT] wait for the page
        [HANDOFF:what they need to do] when it needs them: signing in, a robot check, choosing something you can't
        [DONE:how you know] if the page shows this part is already in the cart
        Rules: set the quantity first, then press Add to Cart once: the app checks the cart itself afterwards, so don't open the \
        cart or judge what's in it. Only ever add this one part. Never check out, buy now, pay, sign in or \
        remove anything. Look at what's in front first: a cookie banner (reject or close it), a tour or tip (Done, Got it, ×) or a \
        pop-up covers the page until it's closed. If a box asks about packaging (cut tape, reel, Digi-Reel), keep cut tape or the default. Close pop-ups \
        that are in the way (cookie banners: reject or close).
        """
        var user = "Part: \(offer.mpn)\(offer.maker.isEmpty ? "" : " by \(offer.maker)")\nQuantity: \(qty)\n\nPage (\(page.url)):\n\(PageReader.focus(page.text, on: offer.mpn, limit: 6_000))\n\n"
        user += scene.describe(vision: vision)
        if !log.isEmpty { user += "\n\nSteps so far:\n" + log.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") }
        if let correction { user += "\n\nYour last answer couldn't be used: \(correction)" }
        user += "\n\nThe one next action?"
        let reply = try await AITool.$current.withValue(.guide) {
            try await OllamaClient.chat(system: system, user: user, images: vision ? [scene.jpeg!] : [], temperature: 0.1)
        }
        DebugHooks.log("Parts cart → \(reply.prefix(200))")
        guard let action = GuideAction.parse(reply) else { return GuideAction(say: "", kind: .wait) }
        return action
    }
}
