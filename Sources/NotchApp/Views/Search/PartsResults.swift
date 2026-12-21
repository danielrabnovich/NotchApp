import SwiftUI

/// A parts list being bought (PartsShopper): what it's doing, where each part is cheapest, the
/// sites chosen with their totals, and the carts once they're filled. Checking out is theirs.
struct PartsResults: View {
    /// Where else the request can go, once nothing's being bought.
    var elsewhere: [SearchReroute] = []
    @ObservedObject private var shop = PartsShopper.shared
    private let tint = AssistantStore.Route.parts.tint

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !shop.plan.isEmpty { plan }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(shop.parts) { PartRow(part: $0) }
                }
            }
            .scrollIndicators(.never)
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "cart").font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if shop.phase.working {
                    ShimmerText(text: shop.status).font(.system(size: 11))
                } else {
                    Text(shop.status).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if case .needsYou = shop.phase {
                Button("Continue") { shop.carryOn() }.buttonStyle(NotchPillButtonStyle(primary: true, height: 22))
            }
            if shop.phase.working {
                Button("Stop") { shop.stop() }.buttonStyle(NotchPillButtonStyle(height: 22))
            }
        }
    }

    private var title: String {
        let n = shop.parts.count
        switch shop.phase {
        case .pricing(let done, let of): return "Pricing \(done) of \(of) parts"
        case .filling(let site): return "Filling the \(site.name) cart"
        case .needsYou: return "Needs you in \(shop.browserName)"
        case .ready: return "Carts ready · \(n) part\(n == 1 ? "" : "s")"
        case .failed: return "Couldn't buy these"
        case .stopped: return "Stopped"
        default: return "Reading \(n == 0 ? "the list" : "\(n) parts")"
        }
    }

    private var plan: some View {
        HStack(spacing: 6) {
            ForEach(shop.plan, id: \.site) { p in
                Button { shop.showCart(p.site) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(p.site.name) · \(p.count)").font(.system(size: 11.5, weight: .semibold))
                        Text(money(p.parts) + (p.shipping > 0 ? " + ~\(money(p.shipping)) ship" : " · free ship"))
                            .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Show the \(p.site.name) cart")
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text("~" + money(shop.total)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                Text("with shipping").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield").foregroundStyle(tint)
            Text("In your \(shop.browserName.isEmpty ? "browser" : shop.browserName) window · pages read by \(shop.readerName.isEmpty ? "…" : shop.readerName) · you check out")
                .lineLimit(1)
            Spacer(minLength: 4)
            if !shop.phase.working { TryMenu(places: elsewhere) }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.white.opacity(0.5))
    }
}

private struct PartRow: View {
    let part: PartsShopper.Part
    @ObservedObject private var shop = PartsShopper.shared

    var body: some View {
        HStack(spacing: 8) {
            Text("\(part.qty)×").font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.5)).frame(width: 34, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(part.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(detail).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if part.state == .suggested {
                Button("Use This") { shop.approve(part.id) }.buttonStyle(NotchPillButtonStyle(primary: true, height: 20))
            }
            badge
        }
        .padding(.vertical, 3).padding(.horizontal, 4)
    }

    private var detail: String {
        if let site = part.buySite, let o = part.offers[site] {
            let unit = part.buyQty > 0 ? part.buyTotal / Double(part.buyQty) : 0
            let more = part.buyQty > part.qty ? " · buying \(part.buyQty) (cheaper)" : ""
            return "\(site.name) · \(money(unit, unit: true)) each · \(money(part.buyTotal))\(more)\(o.maker.isEmpty ? "" : " · \(o.maker)")"
        }
        let found = part.offers.keys.map(\.name).sorted()
        if part.state == .suggested, let o = part.offers.values.first { return "Closest match: \(o.mpn) on \(o.site.name). Check it" }
        return found.isEmpty ? (part.mpn == nil ? part.about : (part.about == part.mpn ? "" : part.about)) : "Found on " + found.joined(separator: ", ")
    }

    @ViewBuilder private var badge: some View {
        switch part.state {
        case .waiting: Image(systemName: "circle.dotted").foregroundStyle(.white.opacity(0.4))
        case .searching, .adding: ProgressView().controlSize(.mini)
        case .priced: Image(systemName: "tag").foregroundStyle(.white.opacity(0.5))
        case .missing: Text("Not found").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.orange)
        case .suggested: EmptyView()
        case .inCart: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .unconfirmed: Image(systemName: "checkmark.circle").foregroundStyle(.yellow).help("Added, but the cart didn't show it. Check the cart.")
        case .failed(let why): Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(why)
        }
    }
}

private func money(_ v: Double, unit: Bool = false) -> String {
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.currencyCode = "USD"
    f.maximumFractionDigits = unit && v < 1 ? 4 : 2
    f.minimumFractionDigits = 2
    return f.string(from: NSNumber(value: v)) ?? String(format: "$%.2f", v)
}
