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

    /// The first start on this Simulator. The page comes, whatever the first connection does.
    func test1TheFirstPage() {
        open()
        XCTAssertTrue(sees("Feed page"), "white page")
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
        save("not-loaded")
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

    private func save(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        XCTAssertNoThrow(try png.write(to: URL(fileURLWithPath: shots).appendingPathComponent("\(name).png")))
    }
}
