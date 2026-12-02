import Foundation
import SwiftUI

/// How the weather looks, in both apps: Open-Meteo's WMO codes as words and SF Symbols, and a
/// temperature's colour (cold blue through mild green-yellow to hot red).
public enum WeatherLook {
    public static func isWet(_ code: Int) -> Bool {
        (51...67).contains(code) || (71...86).contains(code) || code >= 95
    }

    /// Short enough for a tile: "Storms" rather than "Thunderstorms".
    public static func short(_ code: Int) -> String {
        switch code {
        case 51...57: "Drizzle"
        case 71...77, 85, 86: "Snow"
        case 80...82: "Showers"
        case 95...: "Storms"
        default: "Rain"
        }
    }

    public static func describe(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Overcast"
        case 45, 48: "Foggy"
        case 51, 53, 55, 56, 57: "Drizzle"
        case 61, 63, 65, 66, 67: "Rain"
        case 71, 73, 75, 77: "Snow"
        case 80, 81, 82: "Showers"
        case 85, 86: "Snow showers"
        case 95, 96, 99: "Thunderstorms"
        default: "Mixed"
        }
    }

    /// The symbol, with a moon for clear or partly cloudy skies at night.
    public static func symbol(_ code: Int, isDay: Bool = true) -> String {
        if !isDay {
            switch code {
            case 0, 1: return "moon.stars.fill"
            case 2: return "cloud.moon.fill"
            default: break
            }
        }
        return switch code {
        case 0: "sun.max.fill"
        case 1: "sun.min.fill"
        case 2: "cloud.sun.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51, 53, 55, 56, 57: "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67, 80, 81, 82: "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: "cloud.snow.fill"
        case 95, 96, 99: "cloud.bolt.rain.fill"
        default: "cloud.sun.fill"
        }
    }

    /// A temperature's colour, judged in Celsius (pass `fahrenheit` for a °F reading).
    public static func tint(_ temp: Double, fahrenheit: Bool) -> Color {
        let c = fahrenheit ? (temp - 32) * 5 / 9 : temp
        let stops: [(Double, (Double, Double, Double))] = [
            (-10, (0.55, 0.65, 1.0)), (0, (0.45, 0.8, 1.0)), (10, (0.5, 0.9, 0.8)),
            (18, (0.85, 0.92, 0.5)), (25, (1.0, 0.78, 0.35)), (32, (1.0, 0.5, 0.35)), (40, (1.0, 0.35, 0.4)),
        ]
        guard let upper = stops.firstIndex(where: { $0.0 >= c }) else { let t = stops.last!.1; return Color(red: t.0, green: t.1, blue: t.2) }
        guard upper > 0 else { let t = stops[0].1; return Color(red: t.0, green: t.1, blue: t.2) }
        let (t0, a) = stops[upper - 1], (t1, b) = stops[upper]
        let f = (c - t0) / (t1 - t0)
        return Color(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f)
    }

    /// "3 PM", or "15:00" where the clock's 24-hour (a bare "15" reads as a number).
    public static func hour(_ date: Date) -> String {
        let hour = date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
        return hour.allSatisfy(\.isNumber) ? date.formatted(date: .omitted, time: .shortened) : hour
    }
}
