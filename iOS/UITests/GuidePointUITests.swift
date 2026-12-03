import XCTest

/// Point Somewhere Else on a Guide step: the Mac's screen opens full size, a real two-finger pinch
/// zooms it (it once said "Pinch to zoom in" and didn't), a double tap zooms back out, and a tap
/// marks the spot that Click Here sends. Runs on the demo data.
final class GuidePointUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-NPDemo", "YES", "-NPTab", "ask", "-NPOpen", "guide-point"]
        app.launch()
    }

    @MainActor func testPinchZoomsAndATapMarksTheSpot() {
        let screen = app.images["screen"].exists ? app.images["screen"] : app.descendants(matching: .any)["screen"].firstMatch
        XCTAssert(screen.waitForExistence(timeout: 10), "the point picker should open on the Mac's screen")
        XCTAssertEqual(screen.value as? String, "Whole screen")
        let click = app.buttons["Click Here"]
        XCTAssert(click.exists)
        XCTAssertFalse(click.isEnabled, "nothing to send before a spot is marked")
        shot("1-opened")

        screen.pinch(withScale: 3, velocity: 1)
        let zoomed = zoom(screen)
        XCTAssertGreaterThan(zoomed, 150, "a pinch should zoom in (it reads \(screen.value as? String ?? "nil"))")
        shot("2-pinched")

        // Zoomed in, a tap still marks a spot on the picture.
        screen.tap()
        XCTAssert(app.staticTexts["Tap again to move it."].waitForExistence(timeout: 3), "the tap should mark a spot")
        XCTAssert(click.isEnabled, "with a spot marked, Click Here sends it")
        shot("3-marked")

        screen.doubleTap()
        let out = NSPredicate(format: "value == %@", "Whole screen")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: out, object: screen)], timeout: 3), .completed,
                       "a double tap when zoomed goes back to the whole screen")
    }

    /// The percentage in the viewer's accessibility value ("Zoomed 240%"), or 100 for the whole screen.
    private func zoom(_ element: XCUIElement) -> Int {
        let value = element.value as? String ?? ""
        return Int(value.filter(\.isNumber)) ?? 100
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/guide-point-\(name).png"))
        }
    }
}
