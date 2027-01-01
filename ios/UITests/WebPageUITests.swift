import XCTest

/// The web page of a service, with a model of Instagram (instagram-model.html) at www.instagram.com and at
/// www.tiktok.com: no internet and no account. .github/scripts/serve-instagram-model.sh sets that up. The build has PUBLIK_GATE_MODE=optional,
/// so there is no sign-in screen.
final class WebPageUITests: XCTestCase {
    private let app = XCUIApplication()
    private let shots = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? NSTemporaryDirectory()

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-noscroll.onboarded", "YES", "-publik-feedback-step", "YES"]
        app.launchEnvironment = ["DO_NOT_TRACK": "1"]
    }

    // MARK: - Report: the comments disappear when a person scrolls them

    func testCommentsOverAPostScroll() {
        openFromHome()
        press("Open post AAA")
        XCTAssertTrue(sees("Post page"))
        press("View all comments")
        scrollComments("comments-sheet")
    }

    func testAPageOfCommentsScrolls() {
        openFromHome()
        press("Comments of AAA")
        scrollComments("comments-page")
    }

    func testCommentsOfAReelScroll() {
        openFromHome()
        press("Open reel")
        press("Reel comments")
        scrollComments("reel-comments")
    }

    func testALongPostScrolls() {
        openFromHome()
        press("Open post AAA")
        XCTAssertTrue(sees("Post page"))
        app.webViews.firstMatch.swipeUp(velocity: .slow)
        sleep(2)
        save("post-after-swipe")
        XCTAssertTrue(app.staticTexts["End of the post"].isHittable, "the post does not scroll")
    }

    /// The other side: there is still no way to the next Reel.
    func testASwipeOnAReelGoesBack() {
        openFromHome()
        press("Open reel")
        XCTAssertTrue(sees("Reel 1"))
        app.webViews.firstMatch.swipeUp()
        XCTAssertTrue(sees("Feed page"), "a swipe on a Reel does not go back")
    }

    /// Report: "Once you've received a reel you can just continue to scroll." The swipe went back, and the player went
    /// to the next Reel at the same time.
    func testASentReelDoesNotLeadToTheNextOne() {
        openFromHome()
        for swipe in 1...3 {
            press("Open sent reel")
            XCTAssertTrue(sees("Player at Reel 1"))
            app.webViews.firstMatch.swipeUp(velocity: swipe == 1 ? .default : .fast)
            save("sent-reel-\(swipe)")
            XCTAssertTrue(sees("Feed page"), "a swipe on a sent Reel does not go back")
        }
    }

    /// A friend sent the link /reels/<id>/, and "Block Reels" is on. NoScroll took the link out of the chat, and its address
    /// opened the home page. Now that one Reel opens, and the Reels tab stays blocked.
    func testAReelLinkOfAFriendOpensThatReelOnly() {
        openChat()
        app.webViews.links["Reel of a friend"].firstMatch.tap() // the page loads
        XCTAssertTrue(sees("Player at Reel 1"), "the Reel of a friend does not open")
        save("friend-reel-link-1")
        app.webViews.firstMatch.swipeUp()
        XCTAssertTrue(sees("Chat page"), "a swipe does not go back to the chat")
        press("Open Reel of a friend") // a part of the site, no load
        XCTAssertTrue(sees("Player at Reel 1"), "the Reel of a friend does not open in the site")
        app.webViews.firstMatch.swipeUp(velocity: .fast)
        save("friend-reel-link-2")
        XCTAssertTrue(sees("Chat page"), "a quick swipe does not go back to the chat")
        press("Open Reels tab")
        XCTAssertTrue(sees("Feed page"), "the Reels tab opens")
        save("friend-reel-link-tab")
    }

    /// iOS ended the app while the Reel of a friend was open: the same Reel comes back, and it still does not lead on.
    func testAReelLinkOfAFriendComesBackWhenTheAppWasEnded() {
        openChat()
        press("Open Reel of a friend")
        XCTAssertTrue(sees("Player at Reel 1"))
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.terminate()
        app.launch()
        app.buttons["Open Instagram"].firstMatch.tap()
        XCTAssertTrue(sees("Player at Reel 1"), "the Reel does not come back")
        app.webViews.firstMatch.swipeUp()
        save("friend-reel-link-again")
        XCTAssertTrue(sees("Chat page"), "a swipe does not go back to the chat")
    }

    /// "Block Reels" is off: the Reels tab plays its first Reel, and a swipe stays on it. Before, it went from Reel to
    /// Reel, and it still does so when "One video at a time" is off too.
    func testTheReelsTabStaysOnItsFirstReel() {
        openReelsTab()
        for swipe in 1...3 {
            app.webViews.firstMatch.swipeUp(velocity: swipe == 1 ? .default : .fast)
            sleep(2)
            save("reels-tab-\(swipe)")
            XCTAssertTrue(app.webViews.staticTexts["Player at Reel 1"].firstMatch.exists, "a swipe does not stay on the first Reel")
            XCTAssertFalse(app.webViews.staticTexts["Sound on"].firstMatch.exists, "a swipe turns the sound on")
        }
        app.webViews.staticTexts["Player at Reel 1"].firstMatch.tap()
        XCTAssertTrue(sees("Sound on"), "a tap does not turn the sound on")

        app.buttons["Done"].firstMatch.tap()
        setInstagram(["One video at a time": false])
        app.open(URL(string: "noscroll://open/instagram")!)
        press("Open Reels tab")
        XCTAssertTrue(sees("Player at Reel 1"))
        app.webViews.firstMatch.swipeUp()
        XCTAssertTrue(sees("Player at Reel 2"), "the Reels tab does not scroll with the switch off")
        save("reels-tab-switch-off")
    }

    /// iOS ended the app in the middle of the Reels tab, and the page loads again. The first swipe left the tab.
    func testTheReelsTabThatLoadsAgainStaysOnItsReel() {
        openReelsTab()
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.terminate()
        app.launch()
        app.buttons["Open Instagram"].firstMatch.tap()
        XCTAssertTrue(sees("Player at Reel 1"), "the Reel does not come back")
        for swipe in 1...2 {
            app.webViews.firstMatch.swipeUp()
            sleep(2)
            save("reels-tab-again-\(swipe)")
            XCTAssertTrue(app.webViews.staticTexts["Player at Reel 1"].firstMatch.exists, "a swipe leaves the Reel")
        }
    }

    /// The title of the comments does not scroll, so a swipe on it went to the player behind it.
    func testASwipeOnTheTitleOfTheCommentsDoesNotMoveTheReel() {
        openReelsTab()
        press("Reel comments")
        let title = app.webViews.staticTexts["Comments"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "no comments")
        for _ in 1...2 {
            title.swipeUp()
            sleep(2)
        }
        save("reels-tab-comments-title")
        XCTAssertTrue(title.exists, "the comments disappeared")
        XCTAssertTrue(app.webViews.staticTexts["Player at Reel 1"].firstMatch.exists, "the Reel behind the comments moved")
    }

    /// TikTok: a swipe on a video that a friend sent showed a long list of other videos, and at its end another video
    /// started. The switch "One video at a time" of TikTok is in this build, and it is on.
    func testASentTikTokVideoDoesNotLeadToTheNextOne() {
        app.launch()
        app.buttons["Blocks"].firstMatch.tap()
        let live = app.switches["Block LIVE"].firstMatch // only TikTok has it, and the new switch is below it
        for _ in 1...12 where !(live.exists && live.isHittable) { app.swipeUp() }
        dragUp(on: app)
        save("tiktok-switches")
        XCTAssertTrue(app.switches.matching(identifier: "One video at a time").allElementsBoundByIndex
            .contains { $0.frame.minY > live.frame.minY && $0.value as? String == "1" }, "TikTok has no switch that is on")

        app.open(URL(string: "noscroll://open/tiktok")!)
        XCTAssertTrue(sees("Feed page"), "TikTok does not open")
        for swipe in 1...3 {
            press("Open sent video")
            XCTAssertTrue(sees("Video of a friend"))
            XCTAssertFalse(app.webViews.staticTexts["You may like"].exists, "other videos stand below the video")
            if swipe == 1 {
                XCTAssertTrue(sees("It starts again"), "the video does not start again at its end")
                XCTAssertFalse(app.webViews.staticTexts["Another video plays"].exists, "another video starts at the end")
                save("tiktok-end")
            }
            app.webViews.firstMatch.swipeUp(velocity: swipe == 1 ? .default : .fast)
            XCTAssertTrue(sees("Feed page"), "a swipe on a sent video does not go back")
        }
        save("tiktok-after-swipe")
    }

    /// The comments at their end keep the finger: the Reel behind them does not move.
    func testCommentsAtTheirEndDoNotMoveTheReel() {
        openFromHome()
        press("Open reel")
        press("Reel comments")
        let last = app.webViews.staticTexts["Last comment"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 20), "no comments")
        for _ in 1...20 where !last.isHittable { dragUp(.fast) }
        XCTAssertTrue(last.isHittable, "the comments do not scroll to their end")
        for _ in 1...3 { dragUp() }
        save("reel-comments-end")
        XCTAssertTrue(last.isHittable, "the comments disappeared")
        XCTAssertTrue(app.webViews.staticTexts["Reel 1"].firstMatch.isHittable, "the Reel behind the comments moved")
    }

    /// The same for a long caption, in a player that moves with the finger and not with scrolling.
    func testACaptionAtItsEndDoesNotMoveThePlayer() {
        openFromHome()
        press("Open caption")
        XCTAssertTrue(sees("Player at Reel 1"))
        for _ in 1...7 { dragUp() }
        save("caption-end")
        XCTAssertTrue(app.webViews.staticTexts["Last line"].firstMatch.isHittable, "the caption does not scroll")
        XCTAssertTrue(app.webViews.staticTexts["Player at Reel 1"].firstMatch.exists, "the player moved")
    }

    // MARK: - Report: after Done, Instagram opens an old page

    func testAfterDoneTheServiceOpensItsHomePage() {
        openFromHome()
        press("Open post AAA")
        XCTAssertTrue(sees("Post page"))
        leaveAndComeBack()
        XCTAssertTrue(sees("Post page"), "the page goes away when the app comes back")
        app.buttons["Done"].firstMatch.tap()
        openFromHome(launch: false, picture: "after-done")

        // The same after the app was closed from the page's own home.
        app.buttons["Done"].firstMatch.tap()
        app.terminate()
        openFromHome()
    }

    /// iOS ended the app in the background: the page comes back, one time.
    func testThePageComesBackOneTimeWhenTheAppWasEnded() {
        openFromHome()
        press("Open post AAA")
        XCTAssertTrue(sees("Post page"))
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.terminate()
        app.launch()
        app.buttons["Open Instagram"].firstMatch.tap()
        XCTAssertTrue(sees("Post page"), "the page does not come back")
        app.buttons["Done"].firstMatch.tap()
        openFromHome(launch: false)
    }

    // MARK: - A widget tap

    /// The page "Report a Bug" is open. It goes away, its text stays, and the service opens.
    func testAWidgetTapWhileTheReportPageIsOpen() {
        app.launch()
        let bug = app.buttons["Report a Bug"].firstMatch
        XCTAssertTrue(bug.waitForExistence(timeout: 120), "no home screen")
        bug.tap()
        let text = app.textViews["What went wrong, or what is your idea?"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20), "no report page")
        text.tap()
        text.typeText("My text")
        XCUIDevice.shared.press(.home)
        sleep(2)
        // Not app.open: that starts the app again, and then nothing lies over it.
        XCUIDevice.shared.system.open(URL(string: "noscroll://open/instagram")!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if ask.waitForExistence(timeout: 5) { ask.tap() }
        XCTAssertTrue(sees("Feed page"), "the widget tap does nothing")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(bug.waitForExistence(timeout: 20))
        bug.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        XCTAssertEqual(text.value as? String, "My text")
    }

    // MARK: - Steps

    /// A tap on "Open Instagram" on the first screen of NoScroll shows the home page of Instagram.
    private func openFromHome(launch: Bool = true, picture: String? = nil) {
        if launch { app.launch() }
        let open = app.buttons["Open Instagram"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 120), "no home screen")
        open.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 60), "no web page")
        let home = sees("Feed page")
        if let picture { save(picture) }
        if !home { save("not-the-home-page-\(name.filter(\.isLetter))") }
        XCTAssertTrue(home, "Instagram does not open its home page")
    }

    private func openChat() {
        openFromHome()
        press("Open chat")
        XCTAssertTrue(sees("Chat page"), "no chat")
        XCTAssertTrue(app.webViews.links["Reel of a friend"].firstMatch.waitForExistence(timeout: 10), "the link is not in the chat")
    }

    /// "Block Reels" is off for this test only.
    private func openReelsTab() {
        let done = app.buttons["Done"].firstMatch // after it, the next test does not begin on this page
        addTeardownBlock { [self] in
            if done.exists { done.tap() }
            app.launch()
            setInstagram(["Block Reels": true, "One video at a time": true])
        }
        app.launch()
        setInstagram(["Block Reels": false, "One video at a time": true])
        save("reels-tab-switches")
        app.open(URL(string: "noscroll://open/instagram")!)
        press("Open Reels tab")
        XCTAssertTrue(sees("Player at Reel 1"), "the Reels tab does not open")
    }

    /// Blocks has the switches of Instagram at its top.
    private func setInstagram(_ switches: [String: Bool]) {
        app.buttons["Blocks"].firstMatch.tap()
        for (label, on) in switches {
            let row = app.switches[label].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 60), "no switch \(label)")
            let want = on ? "1" : "0"
            if row.value as? String != want {
                let knob = row.switches.firstMatch
                if knob.exists { knob.tap() } else { row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
                sleep(1)
            }
            XCTAssertEqual(row.value as? String, want, "the switch \(label) does not change")
        }
    }

    private func leaveAndComeBack() {
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }

    private func scrollComments(_ picture: String) {
        let first = app.staticTexts["Comment 12"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20), "no comments")
        save("\(picture)-1")
        let top = first.frame.minY
        dragUp()
        save("\(picture)-2")
        XCTAssertTrue(first.exists, "the comments disappeared")
        XCTAssertLessThan(first.frame.minY, top - 50, "the comments do not scroll")
    }

    /// The finger moves on the lower half of the screen, where a sheet has its comments.
    private func dragUp(_ velocity: XCUIGestureVelocity = .default, on element: XCUIElement? = nil) {
        let page = element ?? app.webViews.firstMatch
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                   withVelocity: velocity, thenHoldForDuration: 0)
        sleep(2)
    }

    private func press(_ button: String) {
        let b = app.webViews.buttons[button].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 30), "no button \(button)")
        b.tap()
    }

    private func sees(_ text: String) -> Bool {
        app.webViews.staticTexts[text].firstMatch.waitForExistence(timeout: 30)
    }

    private func save(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        XCTAssertNoThrow(try png.write(to: URL(fileURLWithPath: shots).appendingPathComponent("\(name).png")))
    }
}
