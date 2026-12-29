import XCTest

/// Walks the app against the fake publik (.github/scripts/fake-publik.py) and saves a screenshot
/// of each screen to SHOTS_DIR, in portrait and in landscape.
/// .github/workflows/ios-screens.yml runs it on a 13-inch iPad, an 11-inch iPad and an iPhone.
final class ScreensUITests: XCTestCase {
    private let app = XCUIApplication()
    private let shots = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? NSTemporaryDirectory()
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment = [
            "PUBLIK_API_BASE_URL": "http://127.0.0.1:8787/api/v1",
            "PUBLIK_APP_TOKEN": "pat_ci_fake",
            "PUBLIK_SHEET_EPHEMERAL": "1",
            "DO_NOT_TRACK": "1",
        ]
    }

    func testEveryScreen() throws {
        app.launch()
        let signIn = app.buttons["Sign in with publik"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 120), "no sign-in screen")
        reportButton("the sign-in screen")
        shot("01-sign-in")
        signIn.tap()

        let start = app.buttons["Take your life back"]
        XCTAssertTrue(start.waitForExistence(timeout: 120), "the sign-in did not finish")
        // The system sign-in sheet can still be on top of the welcome screen for a moment.
        let free = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: start)
        if XCTWaiter().wait(for: [free], timeout: 90) != .completed {
            save("sign-in-sheet-left-open")
            XCTFail("the system sign-in sheet stayed over the welcome screen")
        }
        reportButton("the welcome screen")
        shot("02-welcome")
        // The first button now opens the home screen, so walk the story through the second one.
        app.buttons["See what scrolling costs you"].tap()
        let next = app.buttons["Look into the future"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        shot("03-scroll-time")
        next.tap()
        let life = app.buttons["Show me my life"]
        XCTAssertTrue(life.waitForExistence(timeout: 20))
        shot("04-age")
        life.tap()
        let back = app.buttons["Take it back"]
        XCTAssertTrue(back.waitForExistence(timeout: 20))
        sleep(3)
        shot("05-life")
        back.tap()
        let later = app.buttons["Maybe later"]
        // The widget step shows only when the install has the widget.
        if later.waitForExistence(timeout: 20) {
            shot("06-widgets")
            later.tap()
        }
        // "Found a bug? Have an idea?": the last page, one time.
        let gotIt = app.buttons["Got It"]
        XCTAssertTrue(gotIt.waitForExistence(timeout: 20), "no feedback step")
        shot("06-feedback-step")
        gotIt.tap()

        let details = app.buttons["see details"]
        XCTAssertTrue(details.waitForExistence(timeout: 20), "no home screen")
        reportButton("the home screen", open: true)
        shot("07-home")
        details.tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        shot("08-service-settings")
        done.tap()

        app.buttons["Blocks"].firstMatch.tap()
        sleep(1)
        reportButton("Blocks")
        shot("09-blocks")
        app.buttons["Settings"].firstMatch.tap()
        sleep(1)
        reportButton("Settings")
        shot("10-settings")
        let signOut = app.buttons["Sign out"].firstMatch
        XCTAssertTrue(signOut.waitForExistence(timeout: 20))
        signOut.tap()
        XCTAssertTrue(app.staticTexts["Sign out of publik?"].waitForExistence(timeout: 20))
        sleep(1)
        save("11-sign-out-dialog-portrait")
        // Close it: the Cancel button where iOS draws one, else a tap outside (iPad, and iOS 26).
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        }
        sleep(1)

        // The wrapped sites, live and signed out.
        for (service, name) in [("youtube", "12-youtube"), ("instagram", "13-instagram")] {
            app.open(URL(string: "noscroll://open/\(service)")!)
            XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 30))
            sleep(15)
            shot(name)
            app.buttons["Done"].firstMatch.tap()
            sleep(2)
        }
    }

    /// "Report a Bug" is at the top of the page, and with `open` a tap shows the page of the report.
    private func reportButton(_ screen: String, open: Bool = false) {
        let bug = app.buttons["Report a Bug"].firstMatch
        XCTAssertTrue(bug.waitForExistence(timeout: 20) && bug.isHittable, "no bug button on \(screen)")
        // On Home it is left of the "Open ..." button, so look at the height only.
        XCTAssertLessThan(bug.frame.maxY, app.windows.firstMatch.frame.height / 4, "the bug button is not at the top on \(screen)")
        guard open else { return }
        let page = app.textViews["What went wrong, or what is your idea?"]
        bug.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the bug page does not open on \(screen)")
        save("07-report-a-bug")
        // The Escape key of a hardware keyboard closes the page too. On a simulator `.escape` presses no key: it knows Escape only as this sign.
        app.typeKey("\u{241B}", modifierFlags: [])
        XCTAssertTrue(page.waitForNonExistence(timeout: 10), "Escape does not close the bug page on \(screen)")
        if !page.exists { bug.tap() }
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(bug.waitForExistence(timeout: 20))
        sleep(1)
    }

    private func shot(_ name: String) {
        sleep(1)
        save("\(name)-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        save("\(name)-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
    }

    private func save(_ name: String) {
        let image = XCUIScreen.main.screenshot().image
        // Draw it again, so that the file itself is upright (not only its orientation tag).
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let data = UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in
            image.draw(at: .zero)
        }
        XCTAssertNoThrow(try data.write(to: URL(fileURLWithPath: shots).appendingPathComponent("\(name).png")))
    }
}
