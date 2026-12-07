import XCTest

/// Holding Timer or Keep Awake on the Mac tab: the ruler sheet opens, scrubbing it changes the
/// length, and Start sends it. Runs on the demo data.
final class DurationPickerUITests: XCTestCase {
    private var app: XCUIApplication!
    /// The timer ruler's stops (DurationSheet.stops(.timer)), 16pt apart.
    private let stops: [Int] = Array(1...10) + Array(stride(from: 15, through: 60, by: 5)) + Array(stride(from: 75, through: 180, by: 15))
        + Array(stride(from: 210, through: 360, by: 30)) + Array(stride(from: 420, through: 720, by: 60)) + Array(stride(from: 840, through: 1440, by: 120))
    private let step: CGFloat = 16

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-NPDemo", "YES", "-NPTab", "mac", "-NPOpen", "controls"]
        app.launch()
    }

    @MainActor func testScrubbingTheTimerRuler() {
        let card = app.buttons["control.Timer"]
        XCTAssert(card.waitForExistence(timeout: 8))
        card.press(forDuration: 0.6)

        let readout = app.staticTexts["readout"]
        XCTAssert(readout.waitForExistence(timeout: 3), "holding the card should open the ruler")
        shot("1-opened")

        // It opens on the last length picked. Scrub right past the start: it stops at 1 minute.
        let ruler = app.descendants(matching: .any)["ruler"].firstMatch
        // The ruler's accessibility frame spans its scrolled content, so aim by the screen instead.
        let width = app.windows.firstMatch.frame.width - 48
        for _ in 0..<12 where minutes(readout) > 1 { drag(ruler, from: 0.05, to: 0.95) }
        XCTAssertEqual(minutes(readout), 1, "can't scrub below 1 minute")
        shot("2-at-start")

        // A slow drag, held before letting go so there's no fling: 40% of the strip to the left.
        drag(ruler, from: 0.7, to: 0.3)
        let ticks = Int((width * 0.4 / step).rounded())
        let after = minutes(readout)
        shot("3-scrubbed-left")
        XCTAssert(abs(tick(after) - ticks) <= 1, "dragged \(Int(width * 0.4))pt: expected ~\(stops[ticks]) min, got \(after)")

        // A fling to the left goes on past where the finger stops, and settles on a whole minute.
        point(ruler, 0.8).press(forDuration: 0.02, thenDragTo: point(ruler, 0.3), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(2)
        let flung = minutes(readout)
        shot("4-flung")
        XCTAssert(tick(flung) > tick(after) + Int((width * 0.5 / step).rounded()), "a fling should carry on past the finger: got \(flung)")
        XCTAssert(stops.contains(flung), "should settle on a stop: \(readout.label)")

        // Start sends it: the sheet goes and the card counts down from what was picked.
        app.buttons["Start Timer"].tap()
        XCTAssert(readout.waitForNonExistence(timeout: 3))
        let counting = NSPredicate(format: "label CONTAINS %@", "left")
        expectation(for: counting, evaluatedWith: card)
        waitForExpectations(timeout: 4)
        shot("5-started")
    }

    /// Keep Awake's ruler runs through hours and days to "until I turn it off" at the end.
    @MainActor func testKeepAwakeReachesDaysAndForever() {
        let card = app.buttons["control.Keep Awake"]
        XCTAssert(card.waitForExistence(timeout: 8))
        card.press(forDuration: 0.6)
        let readout = app.staticTexts["readout"]
        XCTAssert(readout.waitForExistence(timeout: 3))
        let ruler = app.descendants(matching: .any)["ruler"].firstMatch
        var seen: [String] = [readout.label]
        // About five ticks a drag, so it can't skip past the days.
        for _ in 0..<16 where readout.label != "∞" {
            drag(ruler, from: 0.7, to: 0.45)
            seen.append(readout.label)
            if readout.label.hasSuffix("days") { shot("6-awake-days") }
        }
        shot("7-awake-forever")
        XCTAssertEqual(readout.label, "∞", "passed through \(seen)")
        XCTAssert(seen.contains { $0.hasSuffix("days") }, "should pass through days: \(seen)")
        // And no further.
        drag(ruler, from: 0.85, to: 0.35)
        XCTAssertEqual(readout.label, "∞")
    }

    /// Letting go of a hold mustn't also count as a tap (which would start the timer).
    @MainActor func testHoldDoesNotAlsoTap() {
        let card = app.buttons["control.Keep Awake"]
        XCTAssert(card.waitForExistence(timeout: 8))
        let before = card.label
        card.press(forDuration: 0.8)
        let readout = app.staticTexts["readout"]
        XCTAssert(readout.waitForExistence(timeout: 3))
        // Pull the sheet down without starting anything.
        let top = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))
        top.press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)))
        XCTAssert(readout.waitForNonExistence(timeout: 3))
        sleep(1)
        XCTAssertEqual(card.label, before, "the hold started Keep Awake as if tapped")
        // And a plain tap still works afterwards.
        card.tap()
        let changed = NSPredicate(format: "label != %@", before)
        expectation(for: changed, evaluatedWith: card)
        waitForExpectations(timeout: 3)
    }

    // MARK: Helpers

    private func drag(_ ruler: XCUIElement, from: CGFloat, to: CGFloat) {
        point(ruler, from).press(forDuration: 0.05, thenDragTo: point(ruler, to), withVelocity: .slow, thenHoldForDuration: 0.4)
        usleep(600_000)
    }

    /// A point on the ruler's visible strip (24pt in from each side of the screen), `x` of the way across.
    private func point(_ ruler: XCUIElement, _ x: CGFloat) -> XCUICoordinate {
        let window = app.windows.firstMatch
        let origin = window.coordinate(withNormalizedOffset: .zero)
        return origin.withOffset(CGVector(dx: 24 + (window.frame.width - 48) * x, dy: ruler.frame.midY))
    }

    /// "25:00" is 25, "1:30:00" is 90.
    private func minutes(_ readout: XCUIElement) -> Int {
        let parts = readout.label.split(separator: ":").compactMap { Int($0) }
        return parts.count == 3 ? parts[0] * 60 + parts[1] : parts.first ?? -1
    }

    private func tick(_ minutes: Int) -> Int { stops.firstIndex(of: minutes) ?? -1 }

    /// Saved where the runner is told to (TEST_RUNNER_SHOTS), to look at afterwards.
    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
