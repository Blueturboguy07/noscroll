import XCTest

/// Report: a service opens with a white page, and it stays white. The same model of Instagram as in WebPageUITests, but
/// here its server makes trouble: the test writes the trouble into a file (.github/scripts/fake-instagram.py).
/// These tests run first on a fresh Simulator: there the first connection of a web view was silent without any trouble.
final class WhitePageUITests: XCTestCase {
    private let app = XCUIApplication()
    private let shots = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? NSTemporaryDirectory()
    private lazy var message = app.staticTexts["This page did not load. Check your internet."].firstMatch
    private lazy var tryAgain = app.buttons["Try Again"].firstMatch

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-noscroll.onboarded", "YES", "-publik-feedback-step", "YES"]
        app.launchEnvironment = ["DO_NOT_TRACK": "1"]
    }

    override func tearDown() {
        sleep(2) // the words of a page are there before it is drawn
        save("end-\(name.filter(\.isLetter))")
        write("", to: "trouble")
    }

    /// The first start on this Simulator. The page comes, whatever the first connection does. On a slow computer all its
    /// secure connections can hang for the first minute: then the app says so, and Try Again brings the page.
    func test1TheFirstPage() {
        open()
        if sees("Feed page") { return }
        XCTAssertTrue(message.exists, "white page")
        tryAgain.tap()
        XCTAssertTrue(sees("Feed page"), "Try Again does not bring the page")
    }

    /// The first connections open and nothing comes, no error either.
    func test2ASilentConnection() {
        make("silent", seconds: 5)
        open()
        XCTAssertTrue(sees("Feed page"), "white page")
        XCTAssertFalse(message.exists)
    }

    /// The page fails for 3 seconds. Nobody has to press a button.
    func test3AShortTrouble() {
        make("broken", seconds: 3)
        open()
        XCTAssertTrue(sees("Feed page"), "white page")
        XCTAssertFalse(message.exists)
    }

    func test4TheMessageAndTryAgain() {
        make("broken", seconds: 900)
        open()
        XCTAssertTrue(message.waitForExistence(timeout: 90), "white page, no message")
        sleep(1)
        save("not-loaded")
        XCTAssertLessThan(blue(), 240, "the message has no paper behind it")
        tryAgain.tap()
        sleep(1)
        save("not-loaded-trying")
        XCTAssertTrue(tryAgain.waitForExistence(timeout: 60), "the message does not come back")
        write("", to: "trouble")
        tryAgain.tap()
        XCTAssertTrue(sees("Feed page"), "Try Again does not bring the page")
        XCTAssertFalse(message.exists)
    }

    func test5SilenceShowsTheMessageToo() {
        make("silent", seconds: 900)
        open()
        XCTAssertTrue(message.waitForExistence(timeout: 90), "white page, no message")
        // The app comes to the front: the page comes without a button.
        XCUIDevice.shared.press(.home)
        write("", to: "trouble")
        sleep(3)
        app.activate()
        XCTAssertTrue(sees("Feed page"), "the page does not come when the app comes to the front")
        XCTAssertFalse(message.exists)
    }

    /// iOS ends the process of the page. The workflow ends it when it sees the file.
    func test6TheProcessOfThePageEnds() {
        open()
        XCTAssertTrue(sees("Feed page"), "white page") // the first load can need more than 15 seconds
        app.webViews.buttons["Open post AAA"].firstMatch.tap()
        XCTAssertTrue(sees("Post page"))
        endTheProcess()
        XCTAssertTrue(sees("Post page"), "the page does not come back")
        make("broken", seconds: 900)
        endTheProcess()
        XCTAssertTrue(message.waitForExistence(timeout: 90), "white page, no message")
        write("", to: "trouble")
        tryAgain.tap()
        XCTAssertTrue(sees("Post page"), "Try Again does not bring the page")
    }

    /// The first page goes to another site. That site opens in the Safari sheet, and the screen behind it stayed white.
    func test7TheFirstPageGoesElsewhere() {
        make("elsewhere", seconds: 900)
        open()
        // The sheet is a page of Safari. The first screen of the app has an X with the same name (id "xmark"), so look for
        // another one, and press the point of the screen where the X is when there is none. Press one time only: behind
        // the sheet the same point is the way back to the first screen.
        let close = app.buttons.matching(NSPredicate(format: "label == 'Close' AND identifier != 'xmark'")).firstMatch
        let found = close.waitForExistence(timeout: 20)
        sleep(6)
        save("elsewhere-sheet")
        print("the X of the sheet: \(found ? "\(close.frame)" : "not found, by its place")")
        (found ? close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
               : app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 38, dy: 83))).tap()
        sleep(3)
        save("elsewhere-behind")
        XCTAssertFalse(app.buttons["Open Instagram"].firstMatch.isHittable, "the first screen, not the service")
        XCTAssertTrue(message.waitForExistence(timeout: 20), "white page, no message")
        write("", to: "trouble")
        tryAgain.tap()
        XCTAssertTrue(sees("Feed page"), "Try Again does not bring the page")
    }

    /// A page ends its process each time. It comes back two times, then the home page comes, then the message.
    func test8APageThatEndsAgainAndAgain() {
        open()
        XCTAssertTrue(sees("Feed page"), "white page")
        app.webViews.buttons["Open post AAA"].firstMatch.tap()
        XCTAssertTrue(sees("Post page"))
        for _ in 1...2 {
            endTheProcess()
            XCTAssertTrue(sees("Post page"), "the page does not come back")
        }
        endTheProcess()
        XCTAssertTrue(sees("Feed page"), "the same page comes again and again")
        endTheProcess()
        XCTAssertTrue(message.waitForExistence(timeout: 20), "the page comes again and again, no message")
        tryAgain.tap()
        XCTAssertTrue(sees("Feed page"), "Try Again does not bring the page")
    }

    // MARK: - Steps

    private func open() {
        app.launch()
        let open = app.buttons["Open Instagram"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 120), "no home screen")
        open.tap()
    }

    private func sees(_ text: String) -> Bool {
        app.webViews.staticTexts[text].firstMatch.waitForExistence(timeout: 90)
    }

    private func make(_ trouble: String, seconds: Int) {
        write("\(trouble) \(seconds) \(UUID().uuidString)", to: "trouble")
    }

    private func endTheProcess() {
        write("now", to: "end-process")
        let file = URL(fileURLWithPath: shots).appendingPathComponent("end-process").path
        for _ in 1...30 where FileManager.default.fileExists(atPath: file) { sleep(1) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file), "nobody ended the process")
        sleep(2)
    }

    private func write(_ text: String, to file: String) {
        XCTAssertNoThrow(try text.write(to: URL(fileURLWithPath: shots).appendingPathComponent(file), atomically: true, encoding: .utf8))
    }

    /// How blue the screen is under the bar: white is 255, the paper of the app is 224.
    private func blue() -> UInt8 {
        let screen = XCUIScreen.main.screenshot().image.cgImage!
        let point = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        point.draw(screen.cropping(to: CGRect(x: screen.width / 2, y: screen.height / 4, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return point.data!.load(fromByteOffset: 2, as: UInt8.self)
    }

    private func save(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        XCTAssertNoThrow(try png.write(to: URL(fileURLWithPath: shots).appendingPathComponent("\(name).png")))
    }
}
