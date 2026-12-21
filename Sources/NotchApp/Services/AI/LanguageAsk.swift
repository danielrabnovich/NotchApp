import Foundation

/// A request about words in another language, typed in any language: "переведи гады на english",
/// "traduce hola al inglés", "transliterate gadi from russian to english", "how do you say thank you in
/// japanese". Search sends these to the model as text work, never to the screen, notes or the web.
enum LanguageAsk: Equatable {
    /// Plain translation: the text and the language to put it in.
    case translate(String, to: String)
    /// Answered whole by the model (transliterating, "how do you say", or naming where it's from).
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
            ("English", ["english", "eng", "английский", "английском", "английского", "англ", "англиский", "inglés", "ingles", "anglais", "englisch", "inglese", "inglês", "angielski"]),
            ("Russian", ["russian", "русский", "русском", "русского", "рус", "ruso", "russe", "russisch", "russo", "rosyjski", "російська"]),
            ("Ukrainian", ["ukrainian", "украинский", "украинском", "українська", "ucraniano", "ukrainien", "ukrainisch"]),
            ("Spanish", ["spanish", "испанский", "испанском", "español", "espanol", "espagnol", "spanisch", "spagnolo"]),
            ("French", ["french", "французский", "французском", "francés", "frances", "français", "francais", "französisch", "francese"]),
            ("German", ["german", "немецкий", "немецком", "alemán", "aleman", "allemand", "deutsch", "tedesco"]),
            ("Italian", ["italian", "итальянский", "итальянском", "italiano", "italien", "italienisch"]),
            ("Portuguese", ["portuguese", "португальский", "portugués", "portugues", "português", "portugais", "portugiesisch"]),
            ("Chinese", ["chinese", "mandarin", "китайский", "китайском", "chino", "chinois", "chinesisch"]),
            ("Japanese", ["japanese", "японский", "японском", "japonés", "japones", "japonais", "japanisch"]),
            ("Korean", ["korean", "корейский", "coreano", "coréen", "koreanisch"]),
            ("Hebrew", ["hebrew", "иврит", "hebreo", "hébreu", "hebräisch"]),
            ("Arabic", ["arabic", "арабский", "árabe", "arabe", "arabisch"]),
            ("Polish", ["polish", "польский", "polaco", "polonais", "polnisch", "polski"]),
            ("Dutch", ["dutch", "голландский", "нидерландский", "neerlandés", "néerlandais", "niederländisch", "nederlands"]),
            ("Turkish", ["turkish", "турецкий", "turco", "turc", "türkisch", "türkçe"]),
            ("Greek", ["greek", "греческий", "griego", "grec", "griechisch"]),
            ("Hindi", ["hindi", "хинди"]),
        ]
        var out: [String: String] = [:]
        for (name, words) in table { for w in words { out[w] = name } }
        return out
    }()

    /// The words before a language: "to english", "на английский", "al inglés", "auf Deutsch", "en français".
    private static let into = #"(?:to|into|in|на|в|по|al|a|en|auf|ins|naar|in het|para|em|na|dla)"#
    private static let from = #"(?:from|с|со|из|del|de|du|aus|uit|z)"#

    static func parse(_ query: String) -> LanguageAsk? {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?.!")))
        // "please translate…", "can you transliterate…", "пожалуйста, переведи…"
        if let polite = q.range(of: #"^(please|pls|can you|could you|would you|пожалуйста|по-?жалуйста|можешь|можете)[,\s]+"#,
                                options: [.regularExpression, .caseInsensitive]) {
            q = String(q[polite.upperBound...])
        }
        let lower = q.lowercased()

        // "How do you say thank you in japanese", "how to say gadi in english", "как сказать спасибо по-японски"
        if lower.range(of: #"^(how (do (you|i)|to|would you|does one) (say|write|spell|pronounce)|как (сказать|будет|пишется|написать))\b"#,
                       options: .regularExpression) != nil,
           lower.range(of: #"\b(in|на|по-)\s*\p{L}+$"#, options: .regularExpression) != nil
            || lower.range(of: #"по-\p{L}+$"#, options: .regularExpression) != nil {
            return .ask(q, title: "Say it in another language")
        }

        if let verb = transliterateVerbs.first(where: { lower.hasPrefix($0 + " ") || lower.hasPrefix($0 + ":") }) {
            let rest = q.dropFirst(verb.count).trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
            guard !rest.isEmpty else { return nil }
            return .ask(q, title: "Transliterate")
        }

        guard let verb = translateVerbs.first(where: { lower.hasPrefix($0 + " ") || lower.hasPrefix($0 + ":") }) else { return nil }
        var text = String(q.dropFirst(verb.count)).trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
        var target: String?
        // The language it goes into, at the end: "… на english", "… to spanish", "… al inglés".
        if let m = text.range(of: #"(?:^|\s)"# + into + #"\s+(\p{L}+)$"#, options: [.regularExpression, .caseInsensitive]),
           let name = languageName(in: String(text[m])) {
            target = name
            text = String(text[..<m.lowerBound])
        } else if let m = text.range(of: #"(?:^|\s)по-(\p{L}+)$"#, options: [.regularExpression, .caseInsensitive]),
                  let name = languageName(in: String(text[m]).replacingOccurrences(of: "по-", with: "")) {
            target = name
            text = String(text[..<m.lowerBound])
        }
        // Where it's from: "… from russian", "с русского". Naming it usually means the word is spelled out in
        // Latin letters ("gadi"), so the model reads the whole request.
        let named = text.range(of: #"(?:^|\s)"# + from + #"\s+\p{L}+$"#, options: [.regularExpression, .caseInsensitive])
            .flatMap { languageName(in: String(text[$0])) } != nil
        text = text.trimmingCharacters(in: .whitespaces)
        if named { return .ask(q, title: "Translate to \(target ?? "English")") }
        // English "translate X to Y" with an ordinary target is the command bar's own; take it only when the
        // verb or the target is in another language, or the target is a language spelled another way.
        let englishVerb = verb == "translate"
        if englishVerb, target == nil { return nil }
        // Nouns and infinitives mean other things too ("перевод денег": a money transfer): only with a language.
        if target == nil, !imperatives.contains(verb) { return nil }
        if englishVerb, lower.range(of: #"\s(to|into|in)\s+[a-z]+$"#, options: .regularExpression) != nil { return nil }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”«»‘’ "))
        guard !text.isEmpty else { return nil }
        return .translate(text, to: target ?? "English")
    }

    /// The language a phrase ends with ("на english" → English, "al inglés" → English).
    static func languageName(in phrase: String) -> String? {
        guard let last = phrase.lowercased().split(whereSeparator: { !$0.isLetter }).last else { return nil }
        if let name = languages[String(last)] { return name }
        // Russian case endings: "английскому", "немецкого".
        for (word, name) in languages where word.count > 5 && last.hasPrefix(word.prefix(word.count - 2)) && last.count <= word.count + 2 {
            if word.unicodeScalars.first.map({ CharacterSet(charactersIn: "абвгдежзийклмнопрстуфхцчшщъыьэюя").contains($0) }) == true { return name }
        }
        return nil
    }
}
