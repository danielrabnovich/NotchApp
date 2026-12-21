import Foundation

/// Spots a request about words in another language, typed in any of the languages listed below:
/// "переведи … на english", "traduce … al inglés", "transliterate … from russian", "how do you say … in
/// japanese". It only decides that it is one: the model gets the whole request and works out the text and
/// the language itself, so odd word order or phrasing doesn't matter. Search sends these to the model as
/// text work, never to the screen, notes or the web.
enum LanguageAsk: Equatable {
    case ask(String, title: String)

    /// "Translate" in the languages people type it in. (English "translate …" with no other language
    /// named stays with the command bar's own parser, which also reads the clipboard.)
    static let translateVerbs = ["translate", "переведи", "переведите", "перевести", "перевод", "переклади", "перекласти",
                                 "traduce", "traducir", "tradúceme", "traduis", "traduire", "traduz", "traduza", "traduzir",
                                 "traduci", "tradurre", "übersetze", "übersetzen", "ubersetze", "vertaal", "przetłumacz",
                                 "tłumacz", "çevir", "tercüme et"]
    /// The ones that ask for a translation even with no language named ("переведи привет": into English).
    static let imperatives: Set<String> = ["переведи", "переведите", "переклади", "traduce", "tradúceme", "traduis",
                                           "traduza", "traduci", "übersetze", "ubersetze", "vertaal", "przetłumacz", "çevir"]
    static let transliterateVerbs = ["transliterate", "transliteration of", "romanize", "romanise", "romanization of",
                                     "romanisation of", "транслитерируй", "транслитерация", "транслитом", "transliterar",
                                     "translittérer", "transliterieren"]

    /// Language names (in English and as Russian, Spanish, French, German… speakers type them) → English name.
    static let languages: [String: String] = {
        let table: [(String, [String])] = [
            ("English", ["англійська", "англійською", "englische", "english", "eng", "английский", "английском", "английского", "англ", "англиский", "inglés", "ingles", "anglais", "englisch", "inglese", "inglês", "angielski", "engels", "engelska", "engelsk", "englanti", "angličtina", "anglicky", "angol", "engleză", "ingilizce", "inggris", "anh", "αγγλικά"]),
            ("Russian", ["російська", "російською", "russian", "русский", "русском", "русского", "рус", "ruso", "russe", "russisch", "russo", "rosyjski", "russisch", "ryska", "venäjä", "ruština", "rusça", "rus", "ρωσικά"]),
            ("Ukrainian", ["ukrainian", "украинский", "украинском", "українська", "ucraniano", "ukrainien", "ukrainisch"]),
            ("Spanish", ["іспанська", "spanish", "испанский", "испанском", "español", "espanol", "espagnol", "spanisch", "spagnolo", "spaans", "spanska", "hiszpański", "ispanyolca"]),
            ("French", ["французька", "french", "французский", "французском", "francés", "frances", "français", "francais", "französisch", "francese", "frans", "franska", "francuski", "fransızca"]),
            ("German", ["німецька", "німецькою", "german", "немецкий", "немецком", "alemán", "aleman", "allemand", "deutsch", "tedesco", "duits", "tyska", "niemiecki", "almanca"]),
            ("Italian", ["італійська", "italian", "итальянский", "итальянском", "italiano", "italien", "italienisch"]),
            ("Portuguese", ["portuguese", "португальский", "portugués", "portugues", "português", "portugais", "portugiesisch"]),
            ("Chinese", ["китайська", "chinese", "mandarin", "китайский", "китайском", "chino", "chinois", "chinesisch"]),
            ("Japanese", ["японська", "japanese", "японский", "японском", "japonés", "japones", "japonais", "japanisch"]),
            ("Korean", ["korean", "корейский", "coreano", "coréen", "koreanisch"]),
            ("Hebrew", ["hebrew", "иврит", "hebreo", "hébreu", "hebräisch"]),
            ("Arabic", ["arabic", "арабский", "árabe", "arabe", "arabisch"]),
            ("Polish", ["польська", "polish", "польский", "polaco", "polonais", "polnisch", "polski"]),
            ("Dutch", ["dutch", "голландский", "нидерландский", "neerlandés", "néerlandais", "niederländisch", "nederlands"]),
            ("Turkish", ["turkish", "турецкий", "turco", "turc", "türkisch", "türkçe"]),
            ("Greek", ["greek", "греческий", "griego", "grec", "griechisch", "ελληνικά"]),
            ("Hindi", ["hindi", "хинди", "हिंदी", "hindí"]),
            ("Vietnamese", ["vietnamese", "вьетнамский", "vietnamita", "vietnamien", "vietnamesisch", "tiếng việt"]),
            ("Thai", ["thai", "тайский", "tailandés", "thaï", "thailändisch"]),
            ("Indonesian", ["indonesian", "индонезийский", "indonesio", "indonésien", "indonesisch", "bahasa"]),
            ("Malay", ["malay", "малайский", "malayo", "malais", "malaiisch"]),
            ("Filipino", ["filipino", "tagalog", "тагальский"]),
            ("Bengali", ["bengali", "бенгальский", "bangla"]),
            ("Urdu", ["urdu", "урду"]),
            ("Persian", ["persian", "farsi", "персидский", "фарси", "persa", "persan", "persisch"]),
            ("Swahili", ["swahili", "суахили", "suajili"]),
            ("Czech", ["czech", "чешский", "checo", "tchèque", "tschechisch", "čeština", "česky"]),
            ("Slovak", ["slovak", "словацкий", "eslovaco", "slovaque", "slowakisch"]),
            ("Hungarian", ["hungarian", "венгерский", "húngaro", "hongrois", "ungarisch", "magyar"]),
            ("Romanian", ["romanian", "румынский", "rumano", "roumain", "rumänisch", "română"]),
            ("Bulgarian", ["bulgarian", "болгарский", "búlgaro", "bulgare", "bulgarisch"]),
            ("Serbian", ["serbian", "сербский", "serbio", "serbe", "serbisch", "srpski"]),
            ("Croatian", ["croatian", "хорватский", "croata", "croate", "kroatisch", "hrvatski"]),
            ("Slovenian", ["slovenian", "slovene", "словенский", "esloveno", "slowenisch"]),
            ("Swedish", ["swedish", "шведский", "sueco", "suédois", "schwedisch", "svenska"]),
            ("Norwegian", ["norwegian", "норвежский", "noruego", "norvégien", "norwegisch", "norsk"]),
            ("Danish", ["danish", "датский", "danés", "danois", "dänisch", "dansk"]),
            ("Finnish", ["finnish", "финский", "finlandés", "finnois", "finnisch", "suomi"]),
            ("Estonian", ["estonian", "эстонский", "estonio", "estnisch", "eesti"]),
            ("Latvian", ["latvian", "латышский", "letón", "lettisch", "latviešu"]),
            ("Lithuanian", ["lithuanian", "литовский", "lituano", "litauisch", "lietuvių"]),
            ("Belarusian", ["belarusian", "белорусский", "bielorruso", "weißrussisch", "беларуская"]),
            ("Georgian", ["georgian", "грузинский", "georgiano", "géorgien", "georgisch"]),
            ("Armenian", ["armenian", "армянский", "armenio", "arménien", "armenisch"]),
            ("Azerbaijani", ["azerbaijani", "азербайджанский", "azerí", "aserbaidschanisch"]),
            ("Kazakh", ["kazakh", "казахский", "kazajo", "kasachisch"]),
            ("Uzbek", ["uzbek", "узбекский", "uzbeko", "usbekisch"]),
            ("Latin", ["latin", "латынь", "латинский", "latín", "latein"]),
            ("Yiddish", ["yiddish", "идиш", "jiddisch"]),
            ("Catalan", ["catalan", "каталанский", "catalán", "català", "katalanisch"]),
            ("Basque", ["basque", "баскский", "euskera", "baskisch"]),
            ("Irish", ["irish", "gaelic", "ирландский", "irlandés", "irlandais", "irisch"]),
            ("Welsh", ["welsh", "валлийский", "galés", "gallois", "walisisch"]),
            ("Icelandic", ["icelandic", "исландский", "islandés", "islandais", "isländisch"]),
            ("Afrikaans", ["afrikaans", "африкаанс"]),
            ("Tamil", ["tamil", "тамильский"]),
            ("Punjabi", ["punjabi", "панджаби"]),
            ("Cantonese", ["cantonese", "кантонский", "cantonés"]),
        ]
        var out: [String: String] = [:]
        for (name, words) in table { for w in words { out[w] = name } }
        return out
    }()

    /// The words before a language: "to english", "на английский", "al inglés", "auf Deutsch", "en français".
    private static let into = #"(?:to|into|in|на|в|по|al|a|en|auf|ins|naar|in het|para|em|na|dla)(?:\s+(?:o|a|el|la|le|l'|the|das|het|de|il|lo))?"#
    private static let from = #"(?:from|с|со|из|del|de|du|aus|uit|z)"#

    static func parse(_ query: String) -> LanguageAsk? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // "please translate…", "could you please transliterate…", "пожалуйста, переведи…"
        let lower = q.lowercased().replacingOccurrences(
            of: #"^((please|pls|kindly|can you|could you|would you|will you|пожалуйста|будь ласка|можешь|можете|por favor|bitte)[,\s]+)+"#,
            with: "", options: .regularExpression)
        let target = targetLanguage(in: lower)
        let words = lower.split(separator: " ").count

        // "How do you say … in japanese", "how to spell … in english", "как сказать … по-японски"
        if lower.range(of: #"^(how (do|would|can|should) (you|i|one) (say|write|spell|pronounce)|how to (say|write|spell|pronounce)|как (сказать|будет|пишется|написать|произносится))\b"#,
                       options: .regularExpression) != nil, target != nil {
            return .ask(q, title: "Say it in \(target!)")
        }
        // "Как по-английски будет огурец", "утро по-английски": a word in another language.
        if words <= 6, let m = lower.range(of: #"по-(\p{L}+)"#, options: .regularExpression),
           languageName(in: String(lower[m].dropFirst(3))) != nil,
           lower.range(of: #"^(как\s+)?(\p{L}+\s+)?по-\p{L}+(\s+(будет|сказать))?\b"#, options: .regularExpression) != nil {
            return .ask(q, title: "Say it in \(languageName(in: String(lower[m].dropFirst(3)))!)")
        }
        if let verb = transliterateVerbs.first(where: { startsWithWord(lower, $0) }) {
            guard !rest(of: lower, after: verb).isEmpty else { return nil }
            return .ask(q, title: "Transliterate")
        }
        guard let verb = translateVerbs.first(where: { startsWithWord(lower, $0) }) else { return nil }
        let rest = rest(of: lower, after: verb)
        // "Translate to french" on its own is the command bar's: the clipboard, into French.
        let bare = rest.replacingOccurrences(of: #"^"# + into + #"\s+\p{L}+$"#, with: "", options: .regularExpression)
        guard !bare.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        // Where it's from: "… from czech", "с русского …" (any word after an English "from": Search doesn't know
        // every language's name).
        let source = rest.range(of: #"(?:^|\s)from\s+\p{L}+"#, options: .regularExpression) != nil
            || rest.matches(of: #"(?:^|\s)"# + from + #"\s+(\p{L}+)"#).contains { languageName(in: $0) != nil }
        if target != nil || source { return .ask(q, title: target.map { "Translate to \($0)" } ?? "Translate") }
        // No language named. English "translate …" stays the command bar's (into English, or the clipboard).
        // Elsewhere the verb also means moving money or setting a clock ("переведи 200 баксов брату",
        // "переведи будильник на 7"): a translation only when the words are in another alphabet than the verb
        // ("переведи good luck", "traduce спасибо").
        if verb == "translate" || !imperatives.contains(verb) { return nil }
        guard script(of: verb) != script(of: rest) else { return nil }
        return .ask(q, title: "Translate")
    }

    /// The language a request asks for: "… на english", "… al inglés", "ins Englische", "in japanese", "по-японски".
    static func targetLanguage(in lower: String) -> String? {
        for word in lower.matches(of: #"(?:^|\s)"# + into + #"\s+(\p{L}+)"#) + lower.matches(of: #"по-(\p{L}+)"#) {
            if let name = languageName(in: word) { return name }
        }
        return nil
    }

    private static func rest(of lower: String, after verb: String) -> String {
        String(lower.dropFirst(verb.count)).trimmingCharacters(in: CharacterSet(charactersIn: ",: ").union(.whitespaces))
    }

    private enum Script { case latin, cyrillic, other, none }
    /// The alphabet most of a text's letters are in.
    private static func script(of text: String) -> Script {
        var latin = 0, cyrillic = 0, other = 0
        for u in text.unicodeScalars where CharacterSet.letters.contains(u) {
            switch u.value {
            case 0x41...0x24F: latin += 1
            case 0x400...0x4FF: cyrillic += 1
            default: other += 1
            }
        }
        let top = max(latin, cyrillic, other)
        if top == 0 { return .none }
        return top == latin ? .latin : top == cyrillic ? .cyrillic : .other
    }

    /// Whether `text` starts with `word` as a whole word (then a space or punctuation).
    private static func startsWithWord(_ text: String, _ word: String) -> Bool {
        guard text.hasPrefix(word) else { return false }
        guard let next = text.dropFirst(word.count).first else { return false }
        return next == " " || next == ":" || next == ","
    }

    /// The language a phrase ends with ("на english" → English, "al inglés" → English).
    static func languageName(in phrase: String) -> String? {
        guard let last = phrase.lowercased().split(whereSeparator: { !$0.isLetter }).last else { return nil }
        if let name = languages[String(last)] { return name }
        // Inflected forms: "английскому", "англійську", "Englische", "inglesa".
        for (word, name) in languages where word.count > 5 && last.count >= word.count - 2 && last.count <= word.count + 3
            && last.hasPrefix(word.prefix(word.count - 2)) { return name }
        return nil
    }
}

private extension String {
    /// The first capture group of each match of `pattern`.
    func matches(of pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = self as NSString
        return re.matches(in: self, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : nil
        }
    }
}
