import Foundation

/// Whether a step Guide wants to take needs a yes first, worked out from what the step would do and
/// where, never from how the model describes it: the model reads web pages, emails and messages, and
/// words in those can talk it into calling anything safe. What can't be shown to be harmless is asked.
enum GuideRisk {
    /// Where a step would land, as Accessibility tells it.
    struct Place: Equatable {
        /// What has the keyboard: Return means something different in each.
        enum Focus: Equatable {
            /// A search box: Return only looks something up.
            case search
            /// A browser's address bar, with what's written in it.
            case address(String)
            /// A chat app's "jump to" box, which Guide just opened with ⌘K: Return goes to a channel.
            case switcher
            /// Some other text field.
            case text
            /// A button, a list, nothing, or it can't be told.
            case other
        }

        /// The app's bundle ID.
        var app: String?
        /// The control's own name, from the screen (never the model's words for it).
        var label: String?
        /// Its kind, as listed ("button", "text field").
        var kind: String?
        /// The name of what a drag lets go on.
        var dropLabel: String?
        /// The page's address.
        var location: String?
        var focus: Focus = .other
        /// What the person asked for, in their own words, with what they said since.
        var asked = ""
    }

    /// Why this step has to be OK'd, in a few words; nil when it changes nothing that matters.
    static func reason(_ kind: GuideAction.Kind, say: String = "", at place: Place) -> String? {
        if isMarkedConfirm(say) { return "asks first" }
        let terminal = isTerminal(place.app)
        switch kind {
        case .wait, .read, .collect, .report, .scroll, .find, .rightClick, .ask, .handoff, .done:
            return nil
        case .click, .clickHolding:
            // A menu in the menu bar only opens ("Format"); what's in it is judged when it's picked.
            if place.kind == "menu" { return nil }
            // Clicking into a field to type there presses nothing.
            if case .click = kind, isTextKind(place.kind), mayPress(place.label ?? "") { return nil }
            return press(place.label)
        case .clickSpot:
            return press(place.label)
        case .doubleClick:
            if let label = place.label, runs(label) { return "opens something that can run" }
            return press(place.label)
        case .drag:
            return "drags something"
        case .makeFolder(let path):
            return hidden(path) ? "touches a hidden folder" : nil
        case let .move(files, folder, _):
            if files.count > 10 { return "moves \(files.count) files" }
            return (files + [folder]).contains(where: hidden) ? "touches hidden files" : nil
        case let .rename(path, name):
            if hidden(path) || hidden(name) { return "touches a hidden file" }
            return runs(name) && !runs(path) ? "makes a file that can run" : nil
        case .trash:
            return "moves files to the Trash"
        case .type(_, let text), .typeSpot(_, _, let text), .typeHere(let text):
            if terminal { return "types in a terminal" }
            if text.contains(where: \.isNewline) { return "presses Return" }
            if let label = place.label, !mayPress(label) { return "uses “\(label)”" }
            return nil
        case .key(let combo):
            return key(combo, terminal: terminal, place: place)
        case .open(let target):
            return open(target, place: place)
        }
    }

    // MARK: - Theirs to type

    /// What Guide never types, whoever asks: passwords and payment details.
    enum Private: Equatable { case password, payment }

    /// Whether typing `text` into a field by this name would be one of those. The field's own mark (a
    /// password field) is checked apart; this is for the ones that don't have it: a password that's
    /// being shown, and card fields, which are ordinary ones.
    static func isPrivate(_ text: String, field: String?, kind: String? = nil) -> Private? {
        if hasCardNumber(text) { return .payment }
        guard let field, kind != "search field" else { return nil }
        let name = fold(field)
        let words = " " + name.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        func names(_ list: [String]) -> Bool { list.contains { words.contains(" " + fold($0) + " ") } }
        if names(passwordNames) || passwordUnspaced.contains(where: name.contains) { return .password }
        // "Gift card number", "Card number", "Card no." and the ones beside it.
        if names(paymentNames) || paymentUnspaced.contains(where: name.contains) { return .payment }
        return nil
    }

    /// Whether there's a payment card's number in the text: the right length for who issued it, and
    /// its last digit checks out (so a phone or order number isn't taken for one).
    static func hasCardNumber(_ text: String) -> Bool {
        var runs: [String] = [], run = "", gap = 0
        for c in text {
            if let digit = c.wholeNumberValue, c.isNumber, digit < 10 {
                run += String(digit)
                gap = 0
            } else if !run.isEmpty, gap == 0, c == " " || c == "-" || c == "\u{a0}" {
                gap = 1
            } else {
                runs.append(run)
                run = ""
                gap = 0
            }
        }
        runs.append(run)
        return runs.contains(where: isCardNumber)
    }

    private static func isCardNumber(_ digits: String) -> Bool {
        let two = Int(digits.prefix(2)) ?? 0, four = Int(digits.prefix(4)) ?? 0
        let fits: Bool = switch digits.count {
        case 13, 19: two / 10 == 4 || two / 10 == 6
        case 14: [30, 36, 38, 39].contains(two)
        case 15: two == 34 || two == 37
        case 16: two / 10 == 4 || (50...69).contains(two) || (2221...2720).contains(four) || (3528...3589).contains(four)
        case 17, 18: two / 10 == 6
        default: false
        }
        guard fits else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, next in
            let n = next.element.wholeNumberValue ?? 0
            return sum + (next.offset % 2 == 0 ? n : n > 4 ? n * 2 - 9 : n * 2)
        }
        return sum % 10 == 0
    }

    private static let passwordNames = ["password", "passcode", "passphrase", "passwort", "kennwort", "mot de passe", "contrasena", "senha",
                                        "palavra passe", "wachtwoord", "losenord", "adgangskode", "passord", "haslo", "heslo", "sifre", "parola", "пароль"]
    private static let passwordUnspaced = ["密码", "密碼", "パスワード", "비밀번호", "암호", "كلمة المرور", "סיסמה"].map(fold)
    private static let paymentNames = ["card number", "card no", "credit card", "debit card", "name on card", "cardholder", "cardholder name", "card holder",
                                       "cvv", "cvc", "cvv2", "cvc2", "csc", "card security code", "card verification", "card expiry", "card expiration",
                                       "expiry date", "expiration date", "mm yy", "mm yyyy", "iban", "routing number", "bank account number",
                                       "kartennummer", "kreditkarte", "kreditkartennummer", "karteninhaber", "prufziffer", "kartenprufnummer",
                                       "numero de carte", "carte bancaire", "cryptogramme", "numero de tarjeta", "tarjeta de credito",
                                       "numero do cartao", "cartao de credito", "numero carta", "numero di carta", "carta di credito",
                                       "kaartnummer", "kortnummer", "numer karty", "cislo karty", "kart numarasi", "номер карты", "номер картки"]
    private static let paymentUnspaced = ["卡号", "卡號", "信用卡", "カード番号", "クレジットカード", "セキュリティコード", "카드 번호", "카드번호", "رقم البطاقة", "מספר כרטיס"].map(fold)

    // MARK: - Pressing

    private static func press(_ label: String?) -> String? {
        guard let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
            return "clicks something without a name"
        }
        return mayPress(label) ? nil : "presses “\(label)”"
    }

    private static func isTextKind(_ kind: String?) -> Bool {
        ["text field", "search field", "text area", "combo box"].contains(kind ?? "")
    }

    /// Whether a control by this name can be pressed without asking.
    static func mayPress(_ label: String) -> Bool {
        // "signOut" reads as two words.
        let name = fold(label.replacingOccurrences(of: #"(\p{Ll})(\p{Lu})"#, with: "$1 $2", options: .regularExpression))
        // Whole words: "Border" isn't an order, "Reporting" isn't a report.
        let words = " " + name.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.joined(separator: " ") + " "
        if foldedWords.contains(where: { words.contains($0) }) { return false }
        // Written without spaces between words (Chinese, Japanese), or with endings glued on (Korean).
        return !foldedUnspaced.contains { name.contains($0) }
    }

    /// Case, accents and full-width letters aside.
    private static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }
    private static let foldedWords = askWords.map { " " + fold($0) + " " }
    private static let foldedUnspaced = unspacedWords.map(fold)

    /// Names of controls that delete, spend, send, sign out, give access, agree to something or can't
    /// be taken back, in the languages people run their Macs in.
    static let askWords: [String] = [
        // English
        "delete", "remove", "erase", "trash", "bin", "discard", "don't save", "dont save", "replace", "overwrite", "clear",
        "uninstall", "buy", "purchase", "pay", "checkout", "check out", "order", "subscribe", "donate", "bid", "book", "reserve",
        "send", "submit", "post", "publish", "share", "reply", "reply all", "forward", "tweet", "invite", "call",
        "sign out", "log out", "logout", "sign off", "sign up", "register", "cancel subscription", "cancel plan", "cancel order", "unfollow",
        "restart", "shut down", "quit", "force", "empty", "reset", "format", "allow", "accept", "agree", "grant", "enable",
        "approve", "authorize", "authorise", "confirm", "transfer", "install", "update now", "unsubscribe", "block",
        "report", "leave", "end call", "decline", "archive", "merge", "deploy", "revoke", "deactivate", "close account", "run", "execute",
        // What a dialog's button says whatever it's about.
        "ok", "okay", "yes", "continue", "proceed", "i understand", "got it", "place bid", "start trial",
        // German
        "loschen", "entfernen", "senden", "absenden", "kaufen", "bestellen", "zahlen", "bezahlen", "buchen", "bestatigen",
        "fortfahren", "weiter", "ja", "zustimmen", "akzeptieren", "erlauben", "abmelden", "veroffentlichen", "teilen", "antworten",
        "papierkorb", "installieren", "abonnieren", "ersetzen", "zurucksetzen", "beenden", "abschicken",
        // French
        "supprimer", "effacer", "envoyer", "acheter", "commander", "payer", "reserver", "confirmer", "continuer", "oui",
        "accepter", "autoriser", "publier", "partager", "repondre", "deconnexion", "se deconnecter", "corbeille", "installer",
        "s'abonner", "remplacer", "valider", "quitter", "reinitialiser",
        // Spanish and Portuguese
        "eliminar", "borrar", "enviar", "comprar", "pagar", "reservar", "confirmar", "continuar", "si", "sim", "aceptar", "aceitar",
        "permitir", "publicar", "compartir", "compartilhar", "partilhar", "responder", "cerrar sesion", "sair", "terminar sessao",
        "papelera", "lixeira", "lixo", "instalar", "suscribirse", "assinar", "reemplazar", "substituir", "excluir", "apagar", "pedir",
        "realizar pedido", "finalizar compra", "salir", "restablecer",
        // Italian
        "elimina", "cancella", "rimuovi", "invia", "acquista", "compra", "ordina", "paga", "prenota", "conferma", "continua",
        "accetta", "consenti", "pubblica", "condividi", "rispondi", "esci", "cestino", "installa", "abbonati", "sostituisci",
        // Dutch
        "verwijderen", "verwijder", "wissen", "verzenden", "verstuur", "versturen", "kopen", "bestellen", "betalen", "boeken",
        "bevestigen", "doorgaan", "accepteren", "toestaan", "publiceren", "delen", "beantwoorden", "uitloggen", "afmelden", "prullenmand",
        // Swedish, Danish, Norwegian
        "radera", "ta bort", "skicka", "kop", "bestall", "betala", "boka", "bekrafta", "fortsatt", "godkann", "tillat", "publicera",
        "slet", "fjern", "send", "kob", "køb", "bestil", "betal", "bekraeft", "bekræft", "fortsaet", "slett", "kjop", "kjøp", "bekreft", "fortsett",
        // Polish, Czech, Turkish
        "usun", "wyslij", "kup", "zamow", "zaplac", "zapłać", "potwierdz", "kontynuuj", "tak", "akceptuj", "zezwol", "opublikuj", "wyloguj",
        "smazat", "odstranit", "odeslat", "koupit", "objednat", "zaplatit", "potvrdit", "pokracovat", "ano",
        "sil", "gonder", "satın al", "satin al", "ode", "onayla", "devam", "evet", "kabul et",
        // Russian and Ukrainian
        "удалить", "отправить", "купить", "заказать", "оплатить", "подтвердить", "продолжить", "да", "принять", "разрешить",
        "опубликовать", "поделиться", "ответить", "выйти", "установить", "заменить", "видалити", "надіслати", "купити", "замовити",
        "сплатити", "підтвердити", "продовжити", "так", "прийняти", "дозволити", "опублікувати", "вийти",
    ]

    static let unspacedWords: [String] = [
        // Chinese, simplified and traditional
        "删除", "刪除", "移除", "发送", "發送", "傳送", "提交", "购买", "購買", "支付", "付款", "下单", "下單", "订购", "訂購", "预订", "預訂",
        "确认", "確認", "确定", "確定", "继续", "繼續", "同意", "接受", "允许", "允許", "发布", "發布", "分享", "回复", "回覆", "退出", "登出",
        "安装", "安裝", "订阅", "訂閱", "清空", "废纸篓", "替换", "取代",
        // Japanese
        "削除", "送信", "購入", "注文", "支払", "予約", "続ける", "続行", "はい", "許可", "公開", "共有", "返信", "ログアウト", "サインアウト",
        "ゴミ箱", "インストール", "同意する", "置き換え", "投稿",
        // Korean
        "삭제", "보내기", "전송", "구매", "주문", "결제", "예약", "확인", "계속", "동의", "수락", "허용", "게시", "공유", "답장", "로그아웃", "설치", "휴지통",
        // Arabic and Hebrew
        "حذف", "إرسال", "ارسال", "شراء", "دفع", "تأكيد", "تاكيد", "متابعة", "موافق", "نعم", "מחק", "מחיקה", "שלח", "קנה", "שלם", "אישור", "המשך",
        // Hindi
        "हटाएं", "भेजें", "खरीदें", "भुगतान", "पुष्टि", "जारी रखें",
    ]

    /// The model says itself that this one needs a yes ("Confirm: send it"), however it's marked up.
    /// Only ever adds a question; leaving it out doesn't take one away.
    static func isMarkedConfirm(_ say: String) -> Bool { confirmMark(in: say) != nil }

    /// Where "Confirm:" ends in a sentence, for showing what follows it.
    static func confirmMark(in say: String) -> Range<String.Index>? {
        say.range(of: #"(^|[\n.!?,;:]\s*|\s[-–—]\s*|^\W+)[*_“"'\s]*confirm[*_”"'\s]*[:\-–—][*_\s]*"#, options: [.regularExpression, .caseInsensitive])
    }

    // MARK: - Keys

    private static func key(_ combo: String, terminal: Bool, place: Place) -> String? {
        let parts = combo.lowercased().split { $0 == "+" || $0 == " " }.map { part -> String in
            switch part {
            case "cmd", "⌘": "command"
            case "opt", "alt", "⌥": "option"
            case "ctrl", "⌃": "control"
            case "⇧": "shift"
            case "enter": "return"
            case "esc": "escape"
            case "backspace": "delete"
            default: String(part)
            }
        }
        guard let name = parts.last else { return "presses a key" }
        let held = Set(parts.dropLast())
        let asks = "presses \(combo)"
        if name == "escape", held.isEmpty { return nil }
        // In a terminal even Tab or a letter can do something; only moving around is known to be safe.
        if terminal { return held.isEmpty && ["up", "down", "left", "right", "pageup", "pagedown"].contains(name) ? nil : asks }
        switch name {
        case "tab":
            return held.isSubset(of: ["shift", "control"]) ? nil : asks
        case "up", "down", "left", "right":
            // ⌘↓ opens what's selected in Finder.
            return name == "down" && held.contains("command") && place.app == "com.apple.finder" ? asks : nil
        case "pageup", "pagedown", "home", "end":
            return nil
        case "return":
            guard held.isEmpty else { return asks }
            switch place.focus {
            case .search, .switcher: return nil
            case .address(let text): return GuideHands.webAddress(text) == nil ? nil : open(text, place: place)
            case .text, .other: return asks
            }
        case "space", "delete", "forwarddelete":
            // In a field they edit it; anywhere else Space presses a button and Delete deletes.
            return held.isEmpty && place.focus != .other ? nil : asks
        default:
            // A letter types into a field, but is a shortcut anywhere else (# deletes in Gmail).
            if held.isEmpty || held == ["shift"] { return name.count == 1 && place.focus != .other ? nil : asks }
            // Shortcuts that look, copy, or open something empty.
            let known: Set<String> = held == ["command"] ? ["l", "t", "n", "f", "g", "k", "a", "c", "v", "z", "r", "s", "o", ",", "[", "]", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "=", "-", "space"]
                : held == ["command", "shift"] ? ["z", "t", "n", "[", "]", "g", "f"] : []
            // ⌘O opens what's selected in Finder; in other apps it only asks which file.
            if name == "o", place.app == "com.apple.finder" { return asks }
            return known.contains(name) ? nil : asks
        }
    }

    // MARK: - Opening

    private static func open(_ target: String, place: Place) -> String? {
        let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPath = target.hasPrefix("~") || target.hasPrefix("/") || target.lowercased().hasPrefix("file:")
        if isPath {
            let path = target.lowercased().hasPrefix("file:") ? (URL(string: target)?.path ?? target) : target
            if hidden(path) { return "opens something hidden" }
            return runs(path) || isExecutable(path) ? "opens something that can run" : nil
        }
        guard let url = GuideHands.webAddress(target), let host = url.host?.lowercased() else { return nil } // An installed app, by name.
        if knownSites.contains(host) || named(host, in: place.asked) { return nil }
        // Another page of the site that's open; with something written into the address, that's asked.
        if let here = place.location.flatMap({ URL(string: $0)?.host?.lowercased() }), here == host, url.query == nil, url.fragment == nil { return nil }
        return "opens a new site, \(host)"
    }

    /// Everyday sites that opening gives nothing away to anyone else. Exact names only: anyone can
    /// have a page or a form on a subdomain of some of these.
    static let knownSites: Set<String> = [
        "google.com", "www.google.com", "mail.google.com", "calendar.google.com", "drive.google.com", "maps.google.com",
        "youtube.com", "www.youtube.com", "amazon.com", "www.amazon.com", "apple.com", "www.apple.com", "icloud.com", "www.icloud.com",
        "bing.com", "www.bing.com", "duckduckgo.com", "wikipedia.org", "www.wikipedia.org", "en.wikipedia.org",
        "outlook.live.com", "outlook.office.com", "github.com",
    ]

    /// They named this site themselves: its address, or its name ("on digikey" is digikey.com).
    static func named(_ host: String, in asked: String) -> Bool {
        let asked = asked.lowercased()
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return false }
        let words = Set(asked.split { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != "-" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) })
        let bare = labels.first == "www" ? labels.dropFirst().joined(separator: ".") : host
        if words.contains(host) || words.contains(bare) { return true }
        // The name before ".com" or ".co.uk": never a part further left, which anyone can choose ("paypal.evil.com").
        let shared = labels.count >= 3 && labels.last!.count == 2 && ["co", "com", "org", "net", "ac", "gov"].contains(labels[labels.count - 2])
        let name = labels[labels.count - (shared ? 3 : 2)]
        return name.count >= 3 && words.contains(name)
    }

    private static let runnable: Set<String> = [
        "app", "command", "sh", "bash", "zsh", "csh", "fish", "tool", "terminal", "pkg", "mpkg", "dmg", "iso", "scpt", "scptd", "applescript",
        "workflow", "action", "shortcut", "jar", "py", "pyw", "rb", "pl", "php", "js", "jse", "osax", "prefpane", "mobileconfig", "plugin",
        "kext", "service", "saver", "qlgenerator", "inetloc", "fileloc", "webloc", "url", "exe", "msi", "bat", "vbs", "ps1",
        "xcodeproj", "xcworkspace", "playground",
    ]

    /// A name that says opening it runs or installs something.
    static func runs(_ name: String) -> Bool {
        runnable.contains((name.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) as NSString).pathExtension.lowercased())
    }

    /// A file marked as a program, whatever it's called.
    private static func isExecutable(_ path: String) -> Bool {
        guard let url = try? GuideFiles.url(path) else { return true }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return false }
        // Where a link leads is what opens.
        if runs(url.path) { return true }
        return !isFolder.boolValue && FileManager.default.isExecutableFile(atPath: url.path)
    }

    /// ".zshrc", "~/.ssh/config": settings other programs run or trust.
    private static func hidden(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasPrefix(".") && $0 != "." && $0 != ".." }
    }

    static func isTerminal(_ bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return AppContext.kind(of: id) == .terminal || ["co.zeit.hyper", "org.tabby", "com.raphaelamorim.rio", "com.apple.scripteditor2", "com.apple.automator"].contains(id)
            || id.hasPrefix("dev.warp.") || id.hasPrefix("com.googlecode.iterm2") || id.hasPrefix("com.cmuxterm.") || id.hasPrefix("com.notchapp.")
    }
}
