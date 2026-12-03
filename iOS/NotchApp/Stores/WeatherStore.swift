import CoreLocation
import Foundation
import NotchDesign
import SwiftUI

/// The weather where you are, for Today, as the notch shows it on the Mac: from Open-Meteo (free,
/// no account), asked with a rough location only (the app asks iOS for approximate location, and
/// rounds it to about a kilometre before sending it). Kept for half an hour.
@MainActor
@Observable
final class WeatherStore: NSObject, CLLocationManagerDelegate {
    struct Hour: Codable, Equatable, Identifiable {
        var id: Date { date }
        let date: Date
        let code: Int
        let temp: Double
        let rain: Int
        let uv: Double
        let isDay: Bool
    }

    struct Report: Codable, Equatable {
        let temp: Double
        let feels: Double
        let code: Int
        let isDay: Bool
        let high: Double
        let low: Double
        let rainToday: Int
        let humidity: Int
        let uv: Double
        let wind: Double
        let fahrenheit: Bool
        /// From this hour on, half a day.
        let hours: [Hour]
        let fetched: Date

        func tint(_ temp: Double) -> Color { WeatherLook.tint(temp, fahrenheit: fahrenheit) }

        /// The one thing worth knowing about the next hours, as the Mac's headline says it: when
        /// rain starts (or stops), strong sun, a strong wind; else how it feels out.
        var headline: (text: String, kind: Kind) {
            let next = hours.prefix(12)
            if WeatherLook.isWet(code) {
                if let dry = next.dropFirst().first(where: { $0.rain < 50 }) {
                    return ("\(WeatherLook.short(code)) until \(WeatherLook.hour(dry.date))", .rain)
                }
                return ("\(WeatherLook.short(code)) for hours", .rain)
            }
            if let start = next.dropFirst().first(where: { $0.rain >= 50 }) {
                let what = WeatherLook.isWet(start.code) ? WeatherLook.short(start.code) : "Rain"
                return ("\(what) from \(WeatherLook.hour(start.date))", .rain)
            }
            let sunny = next.filter(\.isDay)
            if let peak = sunny.max(by: { $0.uv < $1.uv }), peak.uv >= 6 {
                if uv >= 6, let end = sunny.first(where: { $0.uv < 6 }) {
                    return ("UV \(Int(uv.rounded())) until \(WeatherLook.hour(end.date))", .sun)
                }
                return ("UV \(Int(peak.uv.rounded())) at \(WeatherLook.hour(peak.date))", .sun)
            }
            if wind >= (fahrenheit ? 25 : 40) { return ("Windy, \(Int(wind.rounded())) \(fahrenheit ? "mph" : "km/h")", .wind) }
            var parts = abs(feels - temp) >= 2 ? ["Feels \(Int(feels.rounded()))°"] : []
            parts.append(rainToday >= 20 ? "Rain \(rainToday)%" : "\(humidity)% humid")
            return (parts.joined(separator: " · "), .calm)
        }

        enum Kind { case rain, sun, wind, calm }
    }

    enum Access { case unknown, granted, denied }

    private(set) var report: Report?
    private(set) var access: Access = .unknown
    private(set) var loading = false
    @ObservationIgnored private let manager = CLLocationManager()
    private static let cacheKey = "weatherReport"
    @ObservationIgnored private var demo = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        access = Self.access(manager.authorizationStatus)
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cached = try? JSONDecoder().decode(Report.self, from: data),
           Calendar.current.isDateInToday(cached.fetched) {
            report = cached
        }
    }

    private static func access(_ status: CLAuthorizationStatus) -> Access {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways: .granted
        case .notDetermined: .unknown
        default: .denied
        }
    }

    func request() {
        manager.requestWhenInUseAuthorization()
    }

    /// Asks again when the forecast is half an hour old (or from yesterday).
    func refreshIfStale() {
        guard !demo, access == .granted, !loading else { return }
        if let report, report.fetched.timeIntervalSinceNow > -30 * 60, Calendar.current.isDateInToday(report.fetched) { return }
        loading = true
        manager.requestLocation()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard !demo else { return }
            access = Self.access(status)
            refreshIfStale()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        Task { @MainActor in await fetch(coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in loading = false }
    }

    private func fetch(_ at: CLLocationCoordinate2D) async {
        defer { loading = false }
        let fahrenheit = Locale.current.measurementSystem == .us
        // About a kilometre: enough for the weather, not enough to say where you are.
        func rounded(_ v: Double) -> String { String(format: "%.2f", v) }
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            .init(name: "latitude", value: rounded(at.latitude)),
            .init(name: "longitude", value: rounded(at.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,relative_humidity_2m,uv_index,is_day"),
            .init(name: "hourly", value: "weather_code,temperature_2m,precipitation_probability,uv_index,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
            .init(name: "wind_speed_unit", value: fahrenheit ? "mph" : "kmh"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "2"),
        ]
        guard let url = comps.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = obj["current"] as? [String: Any],
              let daily = obj["daily"] as? [String: Any],
              let hourly = obj["hourly"] as? [String: Any] else { return }

        func num(_ dict: [String: Any], _ key: String) -> Double { (dict[key] as? NSNumber)?.doubleValue ?? 0 }
        func first(_ key: String) -> Double { ((daily[key] as? [Any])?.first as? NSNumber)?.doubleValue ?? 0 }
        func list(_ key: String) -> [Double] { (hourly[key] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue ?? 0 } }

        // Hours come in the place's local time ("2026-12-01T14:00").
        let clock = DateFormatter()
        clock.dateFormat = "yyyy-MM-dd'T'HH:mm"
        clock.timeZone = TimeZone(secondsFromGMT: (obj["utc_offset_seconds"] as? NSNumber)?.intValue ?? TimeZone.current.secondsFromGMT())
        let times = (hourly["time"] as? [String] ?? []).map { clock.date(from: $0) }
        let codes = list("weather_code"), temps = list("temperature_2m"), rain = list("precipitation_probability")
        let uvs = list("uv_index"), days = list("is_day")
        let thisHour = Date().addingTimeInterval(-3600)
        let hours: [Hour] = times.indices.compactMap { i in
            guard let date = times[i], date > thisHour, i < codes.count, i < temps.count else { return nil }
            return Hour(date: date, code: Int(codes[i]), temp: temps[i], rain: i < rain.count ? Int(rain[i]) : 0,
                        uv: i < uvs.count ? uvs[i] : 0, isDay: i < days.count ? days[i] == 1 : true)
        }
        let next = Report(temp: num(current, "temperature_2m"), feels: num(current, "apparent_temperature"),
                          code: Int(num(current, "weather_code")), isDay: num(current, "is_day") == 1,
                          high: first("temperature_2m_max"), low: first("temperature_2m_min"),
                          rainToday: Int(first("precipitation_probability_max")),
                          humidity: Int(num(current, "relative_humidity_2m")), uv: num(current, "uv_index"),
                          wind: num(current, "wind_speed_10m"), fahrenheit: fahrenheit,
                          hours: Array(hours.prefix(12)), fetched: .now)
        report = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
    }

    #if DEBUG
    func showDemo(_ report: Report) {
        demo = true
        access = .granted
        self.report = report
    }
    #endif
}
