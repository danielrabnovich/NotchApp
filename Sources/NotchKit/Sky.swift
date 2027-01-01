import Foundation

/// When the sun's up and how the moon looks, worked out here (good to a couple of minutes for the
/// sun, and about half an hour for a full moon).
public enum Sky {
    public enum Sun: Equatable, Sendable {
        case times(rise: Date, set: Date)
        /// The far north and south, in summer and in winter.
        case upAllDay, downAllDay
    }

    private static let rad = Double.pi / 180

    /// Sunrise and sunset on a calendar day (in `zone`) at a place.
    public static func sun(on day: Date, latitude: Double, longitude: Double, zone: TimeZone) -> Sun {
        var there = Calendar(identifier: .gregorian), utc = there
        there.timeZone = zone
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var date = there.dateComponents([.year, .month, .day], from: day)
        date.hour = 12
        let noon = utc.date(from: date) ?? day
        // Days since noon on 1 January 2000, at the sun's own noon there.
        let j = (noon.timeIntervalSince1970 / 86_400 - 10_957.5).rounded() + 0.0008 - longitude / 360
        let m = (357.5291 + 0.98560028 * j) * rad
        let center = 1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m)
        let l = m + (center + 282.9372) * rad
        let transit = j + 0.0053 * sin(m) - 0.0069 * sin(2 * l)
        let tilt = asin(sin(l) * sin(23.4397 * rad))
        let lat = latitude * rad
        let over = (sin(-0.833 * rad) - sin(lat) * sin(tilt)) / (cos(lat) * cos(tilt))
        if over < -1 { return .upAllDay }
        if over > 1 { return .downAllDay }
        let half = acos(over) / (2 * .pi)
        func moment(_ days: Double) -> Date { Date(timeIntervalSince1970: (days + 10_957.5) * 86_400) }
        return .times(rise: moment(transit - half), set: moment(transit + half))
    }

    /// Round the month: 0 new, 0.25 first quarter, 0.5 full, 0.75 last quarter.
    public static func moon(at date: Date) -> Double {
        let t = (date.timeIntervalSince1970 / 86_400 - 10_957.5) / 36_525
        let d = 297.8501921 + 445_267.1114034 * t
        let m = (357.5291092 + 35_999.0502909 * t) * rad
        let n = (134.9633964 + 477_198.8675055 * t) * rad
        let dr = d * rad
        var e = d + 6.289 * sin(n) - 2.100 * sin(m)
        e += 1.274 * sin(2 * dr - n) + 0.658 * sin(2 * dr)
        e += 0.214 * sin(2 * n) + 0.110 * sin(dr)
        let round = (e / 360).truncatingRemainder(dividingBy: 1)
        return round < 0 ? round + 1 : round
    }

    /// The next time the moon gets to `phase`.
    public static func next(_ phase: Double, after date: Date) -> Date {
        func ahead(_ d: Date) -> Double {
            let gap = moon(at: d) - phase
            return gap - gap.rounded()
        }
        var a = date
        for _ in 0..<130 {
            let b = a.addingTimeInterval(6 * 3600)
            if ahead(a) < 0, ahead(b) >= 0 {
                var low = a, high = b
                for _ in 0..<16 {
                    let middle = low.addingTimeInterval(high.timeIntervalSince(low) / 2)
                    if ahead(middle) < 0 { low = middle } else { high = middle }
                }
                return high
            }
            a = b
        }
        return a
    }

    public static func name(_ phase: Double) -> String {
        switch phase {
        case ..<0.018, 0.982...: "New moon"
        case ..<0.232: "Waxing crescent"
        case ..<0.268: "First quarter"
        case ..<0.482: "Waxing gibbous"
        case ..<0.518: "Full moon"
        case ..<0.732: "Waning gibbous"
        case ..<0.768: "Last quarter"
        default: "Waning crescent"
        }
    }
}
