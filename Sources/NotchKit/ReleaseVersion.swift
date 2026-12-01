import Foundation

/// A release's version as tagged on GitHub: "1.12.1", "v1.13.0", "1.13.0-beta.2".
/// Numbers compare as numbers (1.10 is newer than 1.9), and a prerelease comes before its release.
public struct ReleaseVersion: Comparable, Sendable, CustomStringConvertible {
    public let numbers: [Int]
    /// "beta.2" for "1.13.0-beta.2"; nil for a release.
    public let prerelease: String?

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        // Build metadata ("+abc") doesn't order anything.
        if let plus = text.firstIndex(of: "+") { text = String(text[..<plus]) }
        let core: Substring
        if let dash = text.firstIndex(of: "-") {
            core = text[..<dash]
            let pre = text[text.index(after: dash)...]
            prerelease = pre.isEmpty ? nil : String(pre)
        } else {
            core = Substring(text)
            prerelease = nil
        }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard let n = Int(part), n >= 0 else { return nil }
            numbers.append(n)
        }
        self.numbers = numbers
    }

    public var isPrerelease: Bool { prerelease != nil }

    public var description: String {
        numbers.map(String.init).joined(separator: ".") + (prerelease.map { "-" + $0 } ?? "")
    }

    public static func < (a: ReleaseVersion, b: ReleaseVersion) -> Bool {
        for i in 0..<max(a.numbers.count, b.numbers.count) {
            let x = i < a.numbers.count ? a.numbers[i] : 0, y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        switch (a.prerelease, b.prerelease) {
        case (nil, nil), (nil, _?): return false
        case (_?, nil): return true
        case let (x?, y?): return comparePrerelease(x, y) < 0
        }
    }

    public static func == (a: ReleaseVersion, b: ReleaseVersion) -> Bool { !(a < b) && !(b < a) }

    /// Semantic Versioning's rule: dot-separated identifiers, numbers below words, numbers by value.
    private static func comparePrerelease(_ a: String, _ b: String) -> Int {
        let x = a.split(separator: "."), y = b.split(separator: ".")
        for i in 0..<max(x.count, y.count) {
            guard i < x.count else { return -1 }
            guard i < y.count else { return 1 }
            switch (Int(x[i]), Int(y[i])) {
            case let (p?, q?): if p != q { return p < q ? -1 : 1 }
            case (_?, nil): return -1
            case (nil, _?): return 1
            case (nil, nil): if x[i] != y[i] { return x[i] < y[i] ? -1 : 1 }
            }
        }
        return 0
    }

    /// Whether a bundle's LSMinimumSystemVersion ("14.2", "15") allows the macOS it would run on.
    public static func system(_ running: (major: Int, minor: Int, patch: Int), satisfies minimum: String?) -> Bool {
        guard let minimum, let needed = ReleaseVersion(minimum) else { return true }
        let have = ReleaseVersion(numbers: [running.major, running.minor, running.patch])
        return !(have < needed)
    }

    private init(numbers: [Int]) {
        self.numbers = numbers
        prerelease = nil
    }
}
