import XCTest

/// Waking the Mac from the Mac tab. The demo Mac is "asleep" at this Mac's own address, which the
/// simulator shares: Wake Mac really knocks on it, and SSH answering stands in for the Mac waking.
/// (A Mac really asleep, answered for by a sleep proxy, needs a real phone and a real Mac.)
final class WakeMacUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-NPDemo", "YES", "-NPTab", "mac", "-NPOpen", "asleep",
                               "-NPDemoWakeAddress", ProcessInfo.processInfo.environment["WAKE_ADDRESS"] ?? "10.0.0.23"]
        app.launch()
    }

    @MainActor func testWakeFromTheAsleepCard() {
        XCTAssert(app.staticTexts["Studio MacBook is asleep"].waitForExistence(timeout: 10), "the asleep card should show")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Living Room can wake it'")).firstMatch.exists)
        shot("1-asleep")

        app.buttons["wake.mac"].tap()
        // Local Network permission, the first time.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        shot("2-waking")
        XCTAssert(app.staticTexts["Studio MacBook is awake"].waitForExistence(timeout: 30), "a knock that's answered means awake")
        shot("3-awake")
    }

    @MainActor func testHowWakingWorks() {
        XCTAssert(app.buttons["How waking works"].waitForExistence(timeout: 10))
        app.buttons["How waking works"].tap()
        XCTAssert(app.navigationBars["Waking Your Mac"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '10.0.0.0/24'")).firstMatch.exists,
                  "the route home names the home network")
        shot("4-help")
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/wake-\(name).png"))
        }
    }
}
