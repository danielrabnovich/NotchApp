import Foundation

/// A city: where it is, and its time zone.
public struct Place: Sendable, Equatable {
    public let name: String
    public let country: String
    public let latitude: Double
    public let longitude: Double
    public let people: Int
    public let zone: String

    /// "Tokyo, Japan"; just "Singapore" for Singapore.
    public var full: String { country.isEmpty || country == name ? name : "\(name), \(country)" }

    /// Kilometres in a straight line over the Earth's surface.
    public func distance(to other: Place) -> Double {
        let r = Double.pi / 180
        let a = pow(sin((other.latitude - latitude) * r / 2), 2)
            + cos(latitude * r) * cos(other.latitude * r) * pow(sin((other.longitude - longitude) * r / 2), 2)
        return 2 * 6371.0088 * asin(min(1, sqrt(a)))
    }
}

/// Cities by name, for the answers that show while you type (Resources/Places.tsv, from
/// scripts/build-places.py). On this Mac: nothing is looked up anywhere.
public final class Places: Sendable {
    public let all: [Place]
    /// The biggest place each name is used for.
    private let byName: [String: Int]
    /// Every name, sorted, for finding what a few letters could be the start of.
    private let names: [String]

    public convenience init?(contentsOf url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        self.init(text)
    }

    public init(_ text: String) {
        var all: [Place] = [], byName: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 7, let lat = Double(f[2]), let lon = Double(f[3]), let people = Int(f[4]) else { continue }
            all.append(Place(name: f[0], country: f[1], latitude: lat, longitude: lon, people: people, zone: f[5]))
            for name in [f[0]] + f[6].split(separator: "|").map(String.init) {
                let key = Self.fold(name)
                // Biggest first in the file: the first to use a name keeps it.
                if !key.isEmpty, byName[key] == nil { byName[key] = all.count - 1 }
            }
        }
        self.all = all
        self.byName = byName
        names = byName.keys.sorted()
    }

    /// Case, accents and punctuation aside: "São Paulo" and "sao paulo", "St. Louis" and "st louis".
    public static func fold(_ s: String) -> String {
        let plain = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")).lowercased()
        let kept = plain.map { $0.isLetter || $0.isNumber ? $0 : $0 == "'" || $0 == "’" || $0 == "." ? "\0" : " " }.filter { $0 != "\0" }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// The place with exactly this name.
    public func named(_ name: String) -> Place? { byName[Self.fold(name)].map { all[$0] } }

    /// What a name being typed is likely to become: the biggest city that starts that way, once
    /// there are three letters and only for a big one ("par" is Paris).
    public func guess(_ start: String) -> Place? {
        let start = Self.fold(start)
        guard start.count >= 3 else { return nil }
        guard let best = starting(with: start).compactMap({ byName[$0] }).min(), all[best].people >= 500_000 else { return nil }
        return all[best]
    }

    /// Whether any name starts like this.
    public func couldBe(_ start: String) -> Bool { !starting(with: Self.fold(start)).isEmpty }

    private func starting(with start: String) -> ArraySlice<String> {
        var low = 0, high = names.count
        while low < high {
            let middle = (low + high) / 2
            if names[middle] < start { low = middle + 1 } else { high = middle }
        }
        var end = low
        while end < names.count, names[end].hasPrefix(start) { end += 1 }
        return names[low..<end]
    }
}
