import AppKit
import Foundation
import Testing
@testable import NotchApp

/// A step is done to what it was chosen for, or not at all.
@Suite struct GuideSightTests {
    private func control(_ id: Int, _ label: String, _ y: CGFloat, kind: String = "button") -> ScreenElement {
        ScreenElement(id: id, kind: kind, label: label, frame: CGRect(x: 100, y: y, width: 80, height: 24))
    }

    @Test func stillThereOrMoved() {
        let save = control(4, "Save", 200)
        #expect(GuideSight.match(save, only: true, in: [control(1, "Delete", 160), control(2, "Save", 200)]) == save.frame)
        // A banner pushed the page down: the same button, further down.
        #expect(GuideSight.match(save, only: true, in: [control(1, "Delete", 200), control(2, "Save", 260)])?.minY == 260)
    }

    @Test func goneOrReplaced() {
        let save = control(4, "Save", 200)
        #expect(GuideSight.match(save, only: true, in: [control(1, "Delete", 200)]) == nil)
        #expect(GuideSight.match(save, only: true, in: [control(1, "Save", 200, kind: "menu item")]) == nil)
        #expect(GuideSight.match(save, only: true, in: []) == nil)
        // Two of them now, neither where it was: no telling which.
        #expect(GuideSight.match(save, only: true, in: [control(1, "Save", 300), control(2, "Save", 400)]) == nil)
    }

    @Test func oneOfSeveralHasToBeWhereItWas() {
        let list = [control(1, "Archive", 100), control(2, "Archive", 140), control(3, "Save", 300)]
        #expect(!GuideSight.isOnly(list[0], in: list) && GuideSight.isOnly(list[2], in: list))
        // The other row's button is the only one left: that isn't the one that was meant.
        #expect(GuideSight.match(list[1], only: false, in: [control(1, "Archive", 100)]) == nil)
        #expect(GuideSight.match(list[1], only: false, in: list)?.minY == 140)
    }

    @Test func gettingTheCursorIsntAnotherField() {
        let field = control(4, "To", 200, kind: "text field")
        #expect(GuideSight.match(field, only: true, in: [control(1, "To" + ScreenElements.cursorMark, 200, kind: "text field")]) == field.frame)
    }

    @Test func anotherWindowOrPage() {
        func elsewhere(_ a: (String?, String?), _ b: (String?, String?)) -> Bool {
            GuideSight.isElsewhere(title: a.0, location: a.1, now: (title: b.0, location: b.1))
        }
        #expect(!elsewhere(("Inbox (3)", nil), ("Inbox (4)", nil)))
        #expect(!elsewhere(("● notes.md", nil), ("notes.md", nil)))
        #expect(elsewhere(("Sam", nil), ("Alex", nil)))
        #expect(elsewhere(("Mail", "https://mail.example/#inbox/1"), ("Mail", "https://mail.example/#inbox/2")))
        // Couldn't be read: nothing to go by.
        #expect(!elsewhere(("Sam", "https://a.example"), (nil, nil)))
        #expect(!elsewhere((nil, nil), ("Alex", "https://a.example")))
    }

    private func picture(_ word: String, caret: Bool = false) throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 600, height: 300).fill()
        (word as NSString).draw(at: NSPoint(x: 275, y: 142), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
        if caret { NSColor.black.setFill(); NSRect(x: 330, y: 140, width: 1, height: 18).fill() }
        return try #require(rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]))
    }

    @Test func aSpotLooksTheSame() throws {
        let spot = CGPoint(x: 300, y: 150)
        let save = try picture("Save")
        #expect(GuideSight.looksSame(save, try picture("Save"), around: spot))
        #expect(GuideSight.looksSame(save, try picture("Save", caret: true), around: spot))
        #expect(!GuideSight.looksSame(save, try picture("Delete"), around: spot))
        #expect(!GuideSight.looksSame(save, try picture(""), around: spot))
        // Changed somewhere else on the screen.
        #expect(GuideSight.looksSame(save, try picture("Delete"), around: CGPoint(x: 90, y: 60)))
        #expect(!GuideSight.looksSame(save, nil, around: spot))
        #expect(!GuideSight.looksSame(save, save, around: CGPoint(x: 5000, y: 5000)))
    }
}

/// What Guide never types: passwords and payment details.
@Suite struct GuidePrivateTypingTests {
    @Test(arguments: ["4242 4242 4242 4242", "4242424242424242", "5555-5555-5555-4444", "378282246310005", "Card: 6011111111111117, exp 12/29",
                      "4242\u{a0}4242\u{a0}4242\u{a0}4242"])
    func cardNumbers(_ text: String) {
        #expect(GuideRisk.hasCardNumber(text))
        #expect(GuideRisk.isPrivate(text, field: "Notes") == .payment)
        #expect(GuideRisk.isPrivate(text, field: nil) == .payment)
    }

    @Test(arguments: ["4242 4242 4242 4241", "+1 (415) 555-0132", "2026-12-31 14:30", "978-0-306-40615-7", "1234567812345678", "123456789012", "Buy 4 of 4242", ""])
    func otherNumbers(_ text: String) {
        #expect(!GuideRisk.hasCardNumber(text))
        #expect(GuideRisk.isPrivate(text, field: "Notes") == nil)
    }

    @Test(arguments: ["Card number", "CVC", "Security code (CVV)", "Name on card", "MM / YY", "Kartennummer", "Numéro de carte", "Número de tarjeta", "カード番号", "卡号"])
    func cardFields(_ field: String) { #expect(GuideRisk.isPrivate("123", field: field) == .payment) }

    @Test(arguments: ["Password", "New password", "Passwort", "Mot de passe", "Contraseña", "パスワード", "密码"])
    func shownPasswords(_ field: String) { #expect(GuideRisk.isPrivate("hello", field: field) == .password) }

    @Test(arguments: ["Name", "To", "Message Sam", "Postcode", "Business card title", "Discard reason", "Search", "Quantity"])
    func ordinaryFields(_ field: String) { #expect(GuideRisk.isPrivate("hello", field: field) == nil) }

    @Test func lookingUpAPasswordManagerIsFine() {
        #expect(GuideRisk.isPrivate("password manager", field: "Search passwords", kind: "search field") == nil)
    }

    @Test func keysThatWriteIntoAField() {
        for combo in ["a", "shift+a", "7", "space", "command+v", "cmd+shift+v"] { #expect(GuideHands.writes(combo), "\(combo)") }
        for combo in ["return", "tab", "shift+tab", "escape", "down", "command+l", "command+a", "delete"] { #expect(!GuideHands.writes(combo), "\(combo)") }
    }
}

/// Checking other apps for updates: asked once, and kept as it was for who had it.
@Suite struct UpdateChecksChoiceTests {
    private func settled(_ stored: [String: Any]) throws -> Bool {
        let name = "NotchTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for (key, value) in stored { defaults.set(value, forKey: key) }
        AppSettings.settleUpdateChecks(in: defaults)
        // Settled once: what a later launch finds is the same.
        let first = defaults.bool(forKey: "updateChecks")
        defaults.set(true, forKey: "leanDefaultsApplied")
        defaults.set(true, forKey: "hasLaunchedBefore")
        AppSettings.settleUpdateChecks(in: defaults)
        #expect(defaults.bool(forKey: "updateChecks") == first)
        return first
    }

    @Test func newInstallsStartWithoutIt() throws { #expect(try !settled([:])) }

    @Test func whoHadItKeepsIt() throws {
        #expect(try settled(["leanDefaultsApplied": true]))
        #expect(try settled(["hasLaunchedBefore": true]))
        #expect(try settled(["hasLaunchedBefore": true, "updateChecks": true]))
    }

    @Test func turnedOffStaysOff() throws { #expect(try !settled(["leanDefaultsApplied": true, "updateChecks": false])) }
}
