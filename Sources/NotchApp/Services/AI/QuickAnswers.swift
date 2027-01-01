import Foundation
import NotchKit

/// Answers that need neither the network nor a model: maths, percentages, unit conversions,
/// the time in other cities and day counts. Instant and offline.
enum QuickAnswers {
    struct Answer: Equatable {
        /// The answer itself, e.g. "36" or "8.05 km".
        let title: String
        /// What was asked, restated, e.g. "15% of 240".
        let subtitle: String
        /// What Return copies.
        let copyValue: String
        let icon: String
    }

    static func answer(_ raw: String) -> Answer? {
        let q = clean(raw)
        guard !q.isEmpty else { return nil }
        return percent(q) ?? conversion(q) ?? timeIn(q) ?? daysUntil(q) ?? today(q) ?? math(q)
    }

    private static func clean(_ raw: String) -> String {
        var q = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["what is ", "what's ", "whats ", "calculate ", "calc ", "convert ", "how much is ", "="]
        where q.hasPrefix(prefix) { q.removeFirst(prefix.count) }
        return q.trimmingCharacters(in: CharacterSet(charactersIn: " ?="))
    }

    // MARK: - Maths

    /// "24/7", "9/11", "1920x1080": more often a saying or a size than a sum, unless it starts with "=".
    static func maybeSum(_ q: String) -> Answer? {
        guard q.range(of: #"^\d{1,5}[/x]\d{1,5}$"#, options: .regularExpression) != nil, math(q) == nil, let sum = math("=" + q) else { return nil }
        return Answer(title: sum.title, subtitle: "\(sum.subtitle) · type =\(q) to get this first", copyValue: sum.copyValue, icon: sum.icon)
    }

    private static func math(_ q: String) -> Answer? {
        guard let sum = Sum(typing: q), sum.finished else { return nil }
        return Answer(title: sum.title, subtitle: sum.detail, copyValue: sum.copy, icon: "equal.circle.fill")
    }

    // MARK: - Percentages

    private static func percent(_ q: String) -> Answer? {
        let pattern = #"^(-?[\d.,]+)\s*(?:%|percent)\s*(of|off)\s*\$?(-?[\d.,]+)$"#
        guard let m = groups(pattern, q), let p = number(m[0]), let base = number(m[2]) else { return nil }
        let value = m[1] == "of" ? base * p / 100 : base * (1 - p / 100)
        return Answer(title: format(value), subtitle: q, copyValue: format(value, grouping: false), icon: "percent")
    }

    // MARK: - Units

    private static func conversion(_ q: String) -> Answer? { measure(q)?.answer }

    /// A conversion with its parts, for drawing. `celsius` only for a temperature.
    struct Measured {
        let amount: Double, from: String, value: Double, to: String, celsius: Double?
        /// What was typed, when it was more than a number and a unit ("5 ft 11 in"), and the answer said another way.
        var asked: String?, also: String?
        let answer: Answer
    }

    static func measured(_ raw: String) -> Measured? { measure(clean(raw)) }

    private static func measure(_ typed: String) -> Measured? {
        // "how many cm in 6 feet", "how many ounces in a pound".
        var q = groups(#"^how many ([a-z°/ ]+?) (?:are |is )?(?:there )?(?:in |is |are )(?:a |an )?(.+)$"#, typed).map { "\($0[1].first?.isNumber == true ? "" : "1 ")\($0[1]) in \($0[0])" } ?? typed
        // 5'11, 5 ft 11 in, 5 feet 11 inches.
        var asked: String?
        if let m = groups(#"^(\d{1,3})\s*(?:'|′|ft|foot|feet)\s*(\d{1,2}(?:\.\d+)?)\s*(?:"|″|''|inches|inch|in)?\s+(?:to|in|into|as)\s+([a-z ]+)$"#, q),
           let feet = Double(m[0]), let inches = Double(m[1]), inches < 12 {
            asked = "\(m[0]) ft \(m[1]) in"
            q = "\(feet * 12 + inches) in in \(m[2])"
        }
        let pattern = #"^(-?[\d.,]+)\s*([a-z°'"/ ]+?)\s+(?:to|in|into|as)\s+([a-z°'"/ ]+?)$"#
        guard let m = groups(pattern, q), let amount = number(m[0]),
              let from = unit(m[1]), let to = unit(m[2]), type(of: from).baseUnit() == type(of: to).baseUnit() else { return nil }
        let result = Measurement(value: amount, unit: from).converted(to: to)
        let value = format(result.value, maxDecimals: 2)
        let answer = Answer(title: "\(value) \(to.symbol)", subtitle: "\(format(amount)) \(from.symbol)",
                            copyValue: format(result.value, grouping: false, maxDecimals: 2), icon: "arrow.left.arrow.right")
        let celsius = (from as? UnitTemperature).map { Measurement(value: amount, unit: $0).converted(to: .celsius).value }
        // 5.91 feet is 5 ft 10.9 in.
        var also: String?
        if to == UnitLength.feet, result.value >= 1, abs(result.value - result.value.rounded()) > 0.005 {
            let tenths = (result.value * 120).rounded()
            also = "\(Int(tenths / 120)) ft \(format(tenths.truncatingRemainder(dividingBy: 120) / 10, maxDecimals: 1)) in"
        }
        return Measured(amount: amount, from: from.symbol, value: result.value, to: to.symbol, celsius: celsius, asked: asked, also: also, answer: answer)
    }

    private static let day = UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
    private static let month = UnitDuration(symbol: "mo", converter: UnitConverterLinear(coefficient: 2_629_746))
    private static let year = UnitDuration(symbol: "yr", converter: UnitConverterLinear(coefficient: 31_556_952))
    private static let week = UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))

    private static func unit(_ raw: String) -> Dimension? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        let table: [String: Dimension] = [
            "mm": UnitLength.millimeters, "millimeter": UnitLength.millimeters, "cm": UnitLength.centimeters,
            "centimeter": UnitLength.centimeters, "m": UnitLength.meters, "meter": UnitLength.meters, "metre": UnitLength.meters,
            "km": UnitLength.kilometers, "kilometer": UnitLength.kilometers, "kilometre": UnitLength.kilometers,
            "in": UnitLength.inches, "inch": UnitLength.inches, "inche": UnitLength.inches, "\"": UnitLength.inches,
            "ft": UnitLength.feet, "foot": UnitLength.feet, "feet": UnitLength.feet, "'": UnitLength.feet,
            "yd": UnitLength.yards, "yard": UnitLength.yards, "mi": UnitLength.miles, "mile": UnitLength.miles,
            "nmi": UnitLength.nauticalMiles,
            "mg": UnitMass.milligrams, "g": UnitMass.grams, "gram": UnitMass.grams, "kg": UnitMass.kilograms,
            "kilogram": UnitMass.kilograms, "kilo": UnitMass.kilograms, "lb": UnitMass.pounds, "lbs": UnitMass.pounds,
            "pound": UnitMass.pounds, "oz": UnitMass.ounces, "ounce": UnitMass.ounces, "st": UnitMass.stones,
            "stone": UnitMass.stones, "tonne": UnitMass.metricTons, "ton": UnitMass.shortTons,
            "c": UnitTemperature.celsius, "°c": UnitTemperature.celsius, "celsius": UnitTemperature.celsius,
            "f": UnitTemperature.fahrenheit, "°f": UnitTemperature.fahrenheit, "fahrenheit": UnitTemperature.fahrenheit,
            "k": UnitTemperature.kelvin, "kelvin": UnitTemperature.kelvin,
            "ml": UnitVolume.milliliters, "milliliter": UnitVolume.milliliters, "l": UnitVolume.liters,
            "liter": UnitVolume.liters, "litre": UnitVolume.liters, "cup": UnitVolume.cups, "tbsp": UnitVolume.tablespoons,
            "tablespoon": UnitVolume.tablespoons, "tsp": UnitVolume.teaspoons, "teaspoon": UnitVolume.teaspoons,
            "floz": UnitVolume.fluidOunces, "fl oz": UnitVolume.fluidOunces, "gal": UnitVolume.gallons,
            "gallon": UnitVolume.gallons, "qt": UnitVolume.quarts, "quart": UnitVolume.quarts, "pt": UnitVolume.pints,
            "pint": UnitVolume.pints,
            "mph": UnitSpeed.milesPerHour, "kph": UnitSpeed.kilometersPerHour, "kmh": UnitSpeed.kilometersPerHour,
            "km/h": UnitSpeed.kilometersPerHour, "m/s": UnitSpeed.metersPerSecond, "knot": UnitSpeed.knots,
            "kn": UnitSpeed.knots,
            "kb": UnitInformationStorage.kilobytes, "mb": UnitInformationStorage.megabytes,
            "gb": UnitInformationStorage.gigabytes, "tb": UnitInformationStorage.terabytes,
            "byte": UnitInformationStorage.bytes,
            "s": UnitDuration.seconds, "sec": UnitDuration.seconds, "second": UnitDuration.seconds,
            "min": UnitDuration.minutes, "minute": UnitDuration.minutes, "h": UnitDuration.hours, "hr": UnitDuration.hours,
            "hour": UnitDuration.hours, "day": day, "week": week, "month": month, "year": year,
            "sq ft": UnitArea.squareFeet, "square feet": UnitArea.squareFeet, "square foot": UnitArea.squareFeet, "sqft": UnitArea.squareFeet, "ft2": UnitArea.squareFeet,
            "sq m": UnitArea.squareMeters, "square meter": UnitArea.squareMeters, "square metre": UnitArea.squareMeters, "sqm": UnitArea.squareMeters, "m2": UnitArea.squareMeters,
            "sq mi": UnitArea.squareMiles, "square mile": UnitArea.squareMiles, "sq km": UnitArea.squareKilometers, "square kilometer": UnitArea.squareKilometers,
            "square kilometre": UnitArea.squareKilometers, "acre": UnitArea.acres, "hectare": UnitArea.hectares, "ha": UnitArea.hectares,
            "cal": UnitEnergy.kilocalories, "calorie": UnitEnergy.kilocalories, "kcal": UnitEnergy.kilocalories, "kj": UnitEnergy.kilojoules,
            "kilojoule": UnitEnergy.kilojoules, "joule": UnitEnergy.joules, "j": UnitEnergy.joules, "kwh": UnitEnergy.kilowattHours,
            "psi": UnitPressure.poundsForcePerSquareInch, "bar": UnitPressure.bars, "kpa": UnitPressure.kilopascals, "mbar": UnitPressure.millibars,
            "hp": UnitPower.horsepower, "horsepower": UnitPower.horsepower, "kw": UnitPower.kilowatts, "kilowatt": UnitPower.kilowatts, "watt": UnitPower.watts, "w": UnitPower.watts,
            "mbit": UnitInformationStorage.megabits, "gbit": UnitInformationStorage.gigabits, "mib": UnitInformationStorage.mebibytes, "gib": UnitInformationStorage.gibibytes,
            "ms": UnitDuration.milliseconds, "pb": UnitInformationStorage.petabytes, "ug": UnitMass.micrograms, "mcg": UnitMass.micrograms,
        ]
        if let u = table[s] { return u }
        if s.hasSuffix("s"), let u = table[String(s.dropLast())] { return u }   // plurals
        if s.hasPrefix("degrees "), let u = table[String(s.dropFirst(8))] { return u }
        return nil
    }

    // MARK: - Time in another city

    private static func timeIn(_ q: String) -> Answer? {
        let place = groups(#"^(?:the )?time (?:is it )?in (.+)$"#, q)?.first
            ?? groups(#"^what time is it in (.+)$"#, q)?.first
            ?? groups(#"^(.+?) time$"#, q)?.first
        guard let place, let zone = timeZone(for: place) else { return nil }
        let now = Date()
        // Follows the system 12/24-hour preference.
        let time = now.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone))
        let dayFormatter = DateFormatter()
        dayFormatter.timeZone = zone
        dayFormatter.dateFormat = "EEEE"
        let diff = (zone.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)) / 60
        let offset: String = {
            if diff == 0 { return "same time as you" }
            let h = abs(diff) / 60, m = abs(diff) % 60
            let amount = m == 0 ? "\(h) hour\(h == 1 ? "" : "s")" : "\(h)h \(m)m"
            return "\(amount) \(diff > 0 ? "ahead" : "behind")"
        }()
        let city = place.split(separator: " ").map { $0.capitalized }.joined(separator: " ")
        return Answer(title: time, subtitle: "\(city) · \(dayFormatter.string(from: now)) · \(offset)",
                      copyValue: time, icon: "clock.fill")
    }

    private static let cityAliases: [String: String] = [
        "nyc": "America/New_York", "new york": "America/New_York", "boston": "America/New_York", "miami": "America/New_York",
        "washington": "America/New_York", "dc": "America/New_York", "atlanta": "America/New_York",
        "charlotte": "America/New_York", "philadelphia": "America/New_York", "toronto": "America/Toronto",
        "chicago": "America/Chicago", "dallas": "America/Chicago", "houston": "America/Chicago", "austin": "America/Chicago",
        "denver": "America/Denver", "phoenix": "America/Phoenix", "la": "America/Los_Angeles",
        "los angeles": "America/Los_Angeles", "sf": "America/Los_Angeles", "san francisco": "America/Los_Angeles",
        "seattle": "America/Los_Angeles", "vancouver": "America/Vancouver", "hawaii": "Pacific/Honolulu",
        "uk": "Europe/London", "england": "Europe/London", "france": "Europe/Paris", "germany": "Europe/Berlin",
        "spain": "Europe/Madrid", "italy": "Europe/Rome", "rome": "Europe/Rome", "netherlands": "Europe/Amsterdam",
        "russia": "Europe/Moscow", "israel": "Asia/Jerusalem", "tel aviv": "Asia/Jerusalem", "dubai": "Asia/Dubai",
        "india": "Asia/Kolkata", "delhi": "Asia/Kolkata", "new delhi": "Asia/Kolkata", "mumbai": "Asia/Kolkata",
        "bangalore": "Asia/Kolkata", "china": "Asia/Shanghai", "beijing": "Asia/Shanghai", "japan": "Asia/Tokyo",
        "korea": "Asia/Seoul", "australia": "Australia/Sydney", "melbourne": "Australia/Melbourne",
        "new zealand": "Pacific/Auckland", "brazil": "America/Sao_Paulo", "mexico": "America/Mexico_City",
        "mexico city": "America/Mexico_City", "ukraine": "Europe/Kyiv", "kyiv": "Europe/Kyiv", "kiev": "Europe/Kyiv",
        "utc": "UTC", "gmt": "GMT",
        "est": "America/New_York", "edt": "America/New_York", "et": "America/New_York", "cst": "America/Chicago", "cdt": "America/Chicago", "ct": "America/Chicago",
        "mst": "America/Denver", "mdt": "America/Denver", "mt": "America/Denver", "pst": "America/Los_Angeles", "pdt": "America/Los_Angeles", "pt": "America/Los_Angeles",
        "bst": "Europe/London", "cet": "Europe/Paris", "cest": "Europe/Paris", "eet": "Europe/Athens", "ist": "Asia/Kolkata", "jst": "Asia/Tokyo", "kst": "Asia/Seoul",
        "sgt": "Asia/Singapore", "hkt": "Asia/Hong_Kong", "aest": "Australia/Sydney", "aedt": "Australia/Sydney", "nzst": "Pacific/Auckland", "nzdt": "Pacific/Auckland",
    ]

    static func timeZone(for place: String) -> TimeZone? {
        let p = place.trimmingCharacters(in: .whitespaces)
        if let id = cityAliases[p] { return TimeZone(identifier: id) }
        let match = TimeZone.knownTimeZoneIdentifiers.first {
            $0.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ").lowercased() } == p
        }
        return match.flatMap(TimeZone.init(identifier:))
    }

    // MARK: - Dates

    enum Countdown: Equatable { case waiting, days(Int, Date) }

    /// "days until Christmas", or the start of it.
    static func countdown(_ raw: String) -> Countdown? {
        let q = clean(raw)
        let asks = #"^(?:(?:how many )?days (?:until|till|til|to|before)|how long (?:until|till|til))"#
        if groups(asks + "()$", q) != nil { return .waiting }
        guard let target = groups(asks + " (.+)$", q)?.first else { return nil }
        if let date = date(from: target) { return .days(days(to: date), date) }
        let could = names + Calendar.current.monthSymbols.map { $0.lowercased() } + Calendar.current.weekdaySymbols.map { $0.lowercased() } + ["tomorrow", "next", "the"]
        return could.contains { $0.hasPrefix(target) } ? .waiting : nil
    }

    private static func days(to date: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: date)).day ?? 0
    }

    private static let names = ["christmas", "christmas day", "christmas eve", "new year", "new years", "new year's", "new years day", "new year's day", "new years eve",
                                "new year's eve", "halloween", "valentines", "valentines day", "valentine's day", "independence day", "july 4th", "4th of july", "thanksgiving",
                                "st patricks day", "st patrick's day"]

    private static func daysUntil(_ q: String) -> Answer? {
        guard case let .days(days, date)? = countdown(q) else { return nil }
        let when = date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year())
        return Answer(title: "\(days) day\(abs(days) == 1 ? "" : "s")", subtitle: "until \(when)",
                      copyValue: "\(days)", icon: "calendar")
    }

    /// "45 days from now", "days since March 3", "days between March 1 and April 15", "what day is July 4".
    struct DateAnswer: Equatable { let title: String, detail: String, days: Int, copy: String? }

    static func dates(_ raw: String, now: Date = Date()) -> DateAnswer? {
        let typed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "?"))
        let q = typed.replacingOccurrences(of: "’", with: "'"), cal = Calendar.current, today = cal.startOfDay(for: now)
        func gap(_ a: Date, _ b: Date) -> Int { cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0 }
        func count(_ n: Int) -> String { "\(abs(n).formatted()) day\(abs(n) == 1 ? "" : "s")" }
        func away(_ n: Int) -> String { n == 0 ? "today" : n == 1 ? "tomorrow" : n == -1 ? "yesterday" : n > 0 ? "in \(count(n))" : "\(count(n)) ago" }
        func long(_ d: Date) -> String { d.formatted(.dateTime.month(.wide).day().year()) }

        let units = #"(\d{1,4}|a|an|one|two|three|four|five|six) (day|week|month|year)s?"#
        if let m = groups("^(?:what(?:'s| is) )?\(units) (from now|from today|ago|later)$", q) ?? groups("^(?:what(?:'s| is) )?in \(units)$", q).map({ $0 + ["from now"] }) {
            let words = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6]
            guard let n = Int(m[0]) ?? words[m[0]] else { return nil }
            let unit: Calendar.Component = m[1] == "day" || m[1] == "week" ? .day : m[1] == "month" ? .month : .year
            guard let date = cal.date(byAdding: unit, value: n * (m[1] == "week" ? 7 : 1) * (m[2] == "ago" ? -1 : 1), to: today) else { return nil }
            let days = gap(today, date)
            return DateAnswer(title: date.formatted(.dateTime.month(.wide).day()), detail: "\(date.formatted(.dateTime.weekday(.wide)))\(cal.isDate(date, equalTo: today, toGranularity: .year) ? "" : ", \(date.formatted(.dateTime.year()))") · \(away(days))", days: days, copy: long(date))
        }
        if let m = groups(#"^(?:how many )?days (?:between|from) (.+?) (?:and|to|until|till) (.+)$"#, q) {
            guard let a = plainDate(m[0], now: now, past: false), let b = plainDate(m[1], now: now, past: false) else { return nil }
            // April to March is next year's March.
            let end = b.date < a.date && !b.hadYear && !a.hadYear ? cal.date(byAdding: .year, value: 1, to: b.date) ?? b.date : b.date
            let days = gap(a.date, end)
            return DateAnswer(title: count(days), detail: "\(long(a.date)) to \(long(end))\(weeks(days))", days: days, copy: "\(abs(days))")
        }
        if let m = groups(#"^(?:(?:how many )?days since|how long since|how long ago was) (.+)$"#, q), let a = plainDate(m[0], now: now, past: true), a.date <= now {
            let days = gap(a.date, today)
            return DateAnswer(title: count(days), detail: "Since \(a.date.formatted(.dateTime.weekday(.wide))), \(long(a.date))\(weeks(days))", days: days, copy: "\(days)")
        }
        if let m = groups(#"^what (?:day|weekday)(?: of the week)? (is|was|will) (.+?)(?: be)?$"#, q), !["it", "today", "it today"].contains(m[1]), let a = plainDate(m[1], now: now, past: m[0] == "was") {
            let days = gap(today, a.date), name = a.date.formatted(.dateTime.weekday(.wide))
            return DateAnswer(title: name, detail: "\(long(a.date)) · \(away(days))", days: days, copy: name)
        }
        return nil
    }

    private static func weeks(_ days: Int) -> String {
        let n = abs(days)
        guard n >= 14 else { return "" }
        return " · \(n / 7) weeks" + (n % 7 == 0 ? "" : " and \(n % 7) day\(n % 7 == 1 ? "" : "s")")
    }

    /// A date written out: "march 3", "3 march 1990", "3/15", "2026-03-15", a holiday, "today". Nothing vaguer, so
    /// "what day is garbage day" isn't one. Without a year it's the next one, or the last.
    private static func plainDate(_ text: String, now: Date, past: Bool) -> (date: Date, hadYear: Bool)? {
        let cal = Calendar.current, today = cal.startOfDay(for: now), year = cal.component(.year, from: now)
        let t = text.replacingOccurrences(of: #"(?<=\d)(st|nd|rd|th)\b|,| of\b|\bthe "#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        switch t {
        case "today", "now": return (today, true)
        case "tomorrow": return cal.date(byAdding: .day, value: 1, to: today).map { ($0, true) }
        case "yesterday": return cal.date(byAdding: .day, value: -1, to: today).map { ($0, true) }
        default: break
        }
        if names.contains(text), let next = date(from: text) {
            guard past, next > today else { return (next, false) }
            return cal.date(byAdding: .year, value: -1, to: next).map { ($0, false) }
        }
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        var parts: (month: Int, day: Int, year: Int?)?
        func month(_ s: String) -> Int? {
            guard s.count >= 3, let i = months.firstIndex(of: String(s.prefix(3))) else { return nil }
            return s.count == 3 || s == "sept" || Calendar(identifier: .gregorian).monthSymbols.indices.contains(i) && DateFormatter.english.monthSymbols[i].lowercased() == s ? i + 1 : nil
        }
        if let m = groups(#"^([a-z]+)\.? (\d{1,2})(?: (\d{4}))?$"#, t), let month = month(m[0]), let day = Int(m[1]) { parts = (month, day, Int(m[2])) }
        else if let m = groups(#"^(\d{1,2}) ([a-z]+)\.?(?: (\d{4}))?$"#, t), let month = month(m[1]), let day = Int(m[0]) { parts = (month, day, Int(m[2])) }
        else if let m = groups(#"^(\d{4})-(\d{1,2})-(\d{1,2})$"#, t), let month = Int(m[1]), let day = Int(m[2]) { parts = (month, day, Int(m[0])) }
        else if let m = groups(#"^(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2}))?$"#, t), let a = Int(m[0]), let b = Int(m[1]) {
            let monthFirst = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current)?.hasPrefix("M") != false
            parts = (monthFirst ? a : b, monthFirst ? b : a, Int(m[2]).map { $0 < 100 ? 2000 + $0 : $0 })
        }
        guard let parts, (1...12).contains(parts.month), (1...31).contains(parts.day) else { return nil }
        func made(_ y: Int) -> Date? {
            guard let d = cal.date(from: DateComponents(year: y, month: parts.month, day: parts.day)), cal.component(.day, from: d) == parts.day else { return nil }
            return d
        }
        if let y = parts.year { return made(y).map { ($0, true) } }
        // (A leap day can be a few years off.)
        let years = past ? Array((0...8).map { year - $0 }) : Array((0...8).map { year + $0 })
        return years.lazy.compactMap(made).first { past ? $0 <= today : $0 >= today }.map { ($0, false) }
    }

    private static func today(_ q: String) -> Answer? {
        guard ["date", "the date", "today's date", "todays date", "what day is it", "what day is today", "day"].contains(q)
        else { return nil }
        let text = Date().formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        return Answer(title: text, subtitle: "Today", copyValue: text, icon: "calendar")
    }

    private static func date(from text: String) -> Date? {
        let cal = Calendar.current
        let now = Date()
        func next(month: Int, day: Int) -> Date? {
            let year = cal.component(.year, from: now)
            for y in [year, year + 1] {
                if let d = cal.date(from: DateComponents(year: y, month: month, day: day)), d >= cal.startOfDay(for: now) { return d }
            }
            return nil
        }
        switch text {
        case "christmas", "christmas day": return next(month: 12, day: 25)
        case "christmas eve": return next(month: 12, day: 24)
        case "new year", "new years", "new year's", "new years day", "new year's day": return next(month: 1, day: 1)
        case "new years eve", "new year's eve": return next(month: 12, day: 31)
        case "st patricks day", "st patrick's day": return next(month: 3, day: 17)
        case "thanksgiving":
            // The fourth Thursday of November.
            for year in [0, 1].map({ cal.component(.year, from: now) + $0 }) {
                let parts = DateComponents(year: year, month: 11, weekday: 5, weekdayOrdinal: 4)
                if let d = cal.date(from: parts), d >= cal.startOfDay(for: now) { return d }
            }
            return nil
        case "halloween": return next(month: 10, day: 31)
        case "valentines", "valentine's day", "valentines day": return next(month: 2, day: 14)
        case "independence day", "july 4th", "4th of july": return next(month: 7, day: 4)
        default: break
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        return detector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.date
    }

    // MARK: - Helpers

    private static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    private static func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: "")) }

    static func format(_ v: Double, grouping: Bool = true, maxDecimals: Int? = nil) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = grouping
        f.maximumFractionDigits = maxDecimals.map { abs(v) < 1 ? max($0, 4) : $0 } ?? (abs(v) >= 100 ? 2 : abs(v) >= 1 ? 4 : 6)
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }
}

private extension DateFormatter {
    static let english: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}
