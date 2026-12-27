import XCTest

final class BugTest: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "app.noscroll"), board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let env = ProcessInfo.processInfo.environment
    var way: String { env["WAY"] ?? "x" }
    override func setUp() { continueAfterFailure = true; XCUIDevice.shared.orientation = .portrait }

    // MARK: helpers
    func say(_ s: String) { print("BUG [\(way)] \(s)") }
    func shot(_ name: String) {
        usleep(700_000)
        let image = XCUIScreen.main.screenshot().image, k = min(1, 1200 / (max(image.size.width, image.size.height) * image.scale))
        let size = CGSize(width: (image.size.width * image.scale * k).rounded(), height: (image.size.height * image.scale * k).rounded())
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        try? data.write(to: URL(fileURLWithPath: env["SHOTS_DIR"]!).appendingPathComponent("\(way)-\(name).png"))
    }
    func check(_ good: Bool, _ what: String) { say("\(good ? "ok   " : "WRONG") \(what)"); if !good { shot("wrong-" + what.prefix(40).map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()); XCTFail(what) } }
    var field: XCUIElement { app.textViews["What went wrong?"] }
    var bug: XCUIElement { app.buttons["Report a Bug"].firstMatch }
    func start(_ more: [String: String] = [:]) { app.launchEnvironment = more; app.launch() }
    func tap(_ e: XCUIElement) { if e.isHittable { e.tap() } else { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() } }
    func post(_ url: String) {
        var r = URLRequest(url: URL(string: url)!); r.httpMethod = "POST"; r.httpBody = Data("{}".utf8); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let done = expectation(description: "post"); URLSession.shared.dataTask(with: r) { _, a, e in self.say("post \(url): \((a as? HTTPURLResponse)?.statusCode ?? -1)"); done.fulfill() }.resume(); wait(for: [done], timeout: 20)
    }
    /// Moves the form with a finger on this label.
    func up(_ label: String, by: CGFloat = -230) {
        let from = app.staticTexts[label].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: by)), withVelocity: 600, thenHoldForDuration: 0.2)
    }
    func home() {
        post("http://127.0.0.1:8787/api/v1/installs/claim"); start(); let b = app.buttons["Take your life back"], d = app.buttons["see details"]
        for _ in 0..<60 { if d.exists { break }; if b.exists { b.tap() }; sleep(1) }
        check(d.exists, "Home")
    }
    func closePage(_ from: String) {
        tap(app.buttons["Close"].firstMatch)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: field)
        check(XCTWaiter().wait(for: [gone], timeout: 10) == .completed, "\(from): Close closes the page")
    }
    /// The button: there, at the top right, and nothing under it or over it.
    func button(_ page: String, open: Bool = false) {
        guard bug.waitForExistence(timeout: 20) else { return check(false, "\(page): the button is there") }
        sleep(1)
        let f = bug.frame, w = app.windows.firstMatch.frame
        var hits: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            let kinds: [XCUIElement.ElementType] = [.button, .staticText, .switch, .textField, .link, .image, .webView]
            if kinds.contains(s.elementType), s.label != "Report a Bug", !s.label.isEmpty || s.elementType == .webView, s.label != "ladybug" {
                let o = s.frame.intersection(f.insetBy(dx: 4, dy: 4)); if !o.isNull, o.width > 1, o.height > 1, s.elementType != .webView || s.frame.height < w.height { hits.append("\(s.elementType.rawValue):\(s.label.prefix(30)) \(s.frame)") }
            }
            s.children.forEach(walk)
        }
        if let s = try? app.snapshot() { walk(s) }
        check(bug.isHittable && f.width >= 43.9 && f.height >= 43.9 && hits.isEmpty, "\(page): button \(f) in \(w.size), right \(Int(w.maxX - f.maxX)), hittable \(bug.isHittable), over \(hits)")
        shot(page)
        if open { bug.tap(); check(field.waitForExistence(timeout: 10), "\(page): a tap opens the page"); sleep(1); closePage(page) }
    }
    func iconMenu(_ name: String, cold: Bool = true) {
        let item = board.buttons["Report a Bug"].firstMatch; var tries = 0
        while tries < 4 { // a slow simulator can take the long press as a tap: the app opens then
            tries += 1
            if cold, app.state != .notRunning { app.terminate(); sleep(1) }
            XCUIDevice.shared.press(.home); sleep(2)
            var icon = board.icons["NoScroll"].firstMatch
            for _ in 0..<4 { if icon.exists && icon.isHittable { break }; board.swipeLeft(); sleep(1); icon = board.icons.matching(identifier: "NoScroll").allElementsBoundByIndex.first { $0.isHittable } ?? board.icons["NoScroll"].firstMatch }
            guard icon.exists, icon.isHittable else { say("no icon, try \(tries)"); continue }
            icon.press(forDuration: [1.2, 1.7, 0.8, 2.4][tries - 1])
            if item.waitForExistence(timeout: 6) { break }
            shot(name + "-no-menu-\(tries)")
            XCUIDevice.shared.press(.home); sleep(1) // out of the mode with the shaking icons
        }
        check(item.exists, "\(name): the icon menu has Report a Bug (try \(tries), app state \(app.state.rawValue))")
        guard item.exists else { return }
        shot(name + "-menu")
        for _ in 0..<3 { if item.exists { item.tap() }; if app.wait(for: .runningForeground, timeout: 12) { break } }
        check(app.wait(for: .runningForeground, timeout: 25) && field.waitForExistence(timeout: 20), "\(name): the icon menu opens the page")
        shot(name + "-page")
    }
    func link(_ name: String) {
        app.open(URL(string: "noscroll://open/youtube")!)
        check(app.navigationBars["YouTube"].waitForExistence(timeout: 25), "\(name): a widget link still opens the service")
    }
    func pastWelcome() { let b = app.buttons["Take your life back"]; if b.waitForExistence(timeout: 30) { b.tap() }; check(app.buttons["see details"].waitForExistence(timeout: 20), "Home shows") }

    // MARK: a fresh install
    func test1IconBeforeTheFirstStart() {
        iconMenu("1-icon-first-start"); guard field.exists else { return }
        closePage("first start"); check(app.buttons["Sign in with publik"].waitForExistence(timeout: 30), "the sign-in page is under it")
    }
    func test2Walk() {
        start(); check(app.buttons["Sign in with publik"].waitForExistence(timeout: 60), "the sign-in page")
        button("2a-sign-in", open: true)
        app.terminate(); post("http://127.0.0.1:8787/api/v1/installs/claim"); start()
        check(app.buttons["Take your life back"].waitForExistence(timeout: 60), "the welcome page")
        button("2b-welcome", open: true)
        app.buttons["See what scrolling costs you"].tap(); check(app.buttons["Look into the future"].waitForExistence(timeout: 20), "scroll time")
        button("2c-scroll-time"); app.buttons["Look into the future"].tap()
        check(app.buttons["Show me my life"].waitForExistence(timeout: 20), "age"); sleep(1); check(!bug.exists, "2d-age: no button on the age sheet"); shot("2d-age")
        app.buttons["Show me my life"].tap(); check(app.buttons["Take it back"].waitForExistence(timeout: 20), "life"); sleep(3)
        button("2e-life"); app.buttons["Take it back"].tap()
        let later = app.buttons["Maybe later"]; if later.waitForExistence(timeout: 10) { button("2f-widgets"); later.tap() }
        check(app.buttons["see details"].waitForExistence(timeout: 20), "Home"); button("2g-home", open: true)
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(2); button("2g-home-landscape"); XCUIDevice.shared.orientation = .portrait; sleep(2)
        app.buttons["Blocks"].firstMatch.tap(); button("2h-blocks", open: true)
        app.swipeUp(); sleep(1); shot("2h-blocks-scrolled")
        app.buttons["Settings"].firstMatch.tap(); button("2i-settings", open: true)
        app.swipeUp(); sleep(1); shot("2i-settings-scrolled")
        app.open(URL(string: "noscroll://open/youtube")!); check(app.navigationBars["YouTube"].waitForExistence(timeout: 25), "web page"); sleep(8)
        button("2j-web", open: true)
    }
    func test3Report() {
        home(); app.buttons["Settings"].firstMatch.tap(); sleep(1); app.buttons["Home"].firstMatch.tap(); sleep(1)
        bug.tap(); check(field.waitForExistence(timeout: 10), "the page"); shot("3a-empty")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(2); shot("3a-landscape"); XCUIDevice.shared.orientation = .portrait; sleep(2)
        let send = app.buttons["Send Report"]; check(!send.isEnabled, "Send is off with no text")
        field.tap(); sleep(1); field.typeText("Too short"); check(!send.isEnabled, "Send is off with 9 characters")
        field.typeText(". The Reels tab comes back after I open Instagram two times.")
        check(send.isEnabled && send.isHittable, "Send is on, and in sight with the keyboard (\(send.frame), keyboard \(app.keyboards.firstMatch.exists ? "\(app.keyboards.firstMatch.frame)" : "none"))"); shot("3b-keyboard")
        let mail = app.textFields["Email (optional)"]; up("Screenshots (optional)"); sleep(1); tap(mail); sleep(1); mail.typeText("test@example.com"); check(mail.isHittable, "the mail field is in sight with the keyboard (\(mail.frame))"); shot("3c-mail")
        if !app.buttons["Add Screenshot"].isHittable { up("Email (optional)", by: 200); sleep(1) }; tap(app.buttons["Add Screenshot"])
        let photos = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo' OR label BEGINSWITH 'Screenshot'"))
        if #available(iOS 26, *) { // the picker is another process and shows no elements here: use places on the iPhone 17
            sleep(40); shot("3d-picker"); let at = { (x: CGFloat, y: CGFloat) in self.app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap(); sleep(2) }
            at(66, 411); at(201, 411); shot("3e-picked"); at(363, 144)
        } else { _ = photos.firstMatch.waitForExistence(timeout: 60); sleep(2); shot("3d-picker") }
        let photo = photos.allElementsBoundByIndex.filter { $0.isHittable }
        say("photos in the picker: \(photo.count)")
        if photo.isEmpty { try? app.debugDescription.write(toFile: env["SHOTS_DIR"]! + "/\(way)-picker.txt", atomically: true, encoding: .utf8) }
        if let p = photo.first { p.tap(); sleep(1); if photo.count > 1 { photo[1].tap() }; sleep(1); shot("3e-picked") }
        let add = app.buttons.matching(NSPredicate(format: "label == 'Add' OR label == 'Done' OR label == 'Choose' OR label == 'Select'")).allElementsBoundByIndex.first { $0.isHittable }
        if let add { add.tap() } else { try? app.debugDescription.write(toFile: env["SHOTS_DIR"]! + "/\(way)-picker-add.txt", atomically: true, encoding: .utf8) }
        check(app.buttons["Remove Screenshot 1"].waitForExistence(timeout: 15), "the picture is on the page"); sleep(1); shot("3f-full")
        up("Email (optional)"); sleep(1); shot("3g-full-down")
        send.tap(); check(app.staticTexts["Report sent"].waitForExistence(timeout: 20), "the report is sent"); shot("3h-sent")
        app.buttons["Done"].firstMatch.tap(); sleep(1); check(bug.waitForExistence(timeout: 5) && !field.exists, "Done closes the page")
        for (mode, url, words) in [("many", "http://127.0.0.1:8791/api/report?many", "That is a lot of reports"), ("offline", "http://127.0.0.1:9/api/report", "publik is not reachable")] {
            app.terminate(); start(["PUBLIK_REPORT_URL": url]); check(bug.waitForExistence(timeout: 60), "Home"); bug.tap(); _ = field.waitForExistence(timeout: 10)
            field.tap(); field.typeText("This text must stay here."); send.tap()
            check(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 20), "\(mode): the failure has a sentence"); shot("3i-\(mode)")
            check(field.value as? String == "This text must stay here.", "\(mode): the text stays"); closePage(mode); bug.tap(); _ = field.waitForExistence(timeout: 10)
            check(field.value as? String == "This text must stay here.", "\(mode): the text stays after Close too")
        }
    }
    func test4IconOpenApp() { home(); link("open app"); iconMenu("4-icon-open", cold: false); if field.exists { closePage("open app") } }
    func test5IconClosedApp() { app.terminate(); sleep(2); iconMenu("5-icon-closed"); if field.exists { closePage("closed app") }; app.terminate(); sleep(2); link("closed app") }
    /// The person throws the app out of the app switcher: iOS forgets the scene session.
    func test6IconAfterSwipe() {
        guard board.frame.height > 700 else { return say("no app switcher test on a phone with a home button") }
        start(); sleep(4)
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999)).press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)), withVelocity: 400, thenHoldForDuration: 1.2)
        sleep(1); shot("6-switcher")
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)), withVelocity: 1500, thenHoldForDuration: 0)
        sleep(3); say("state after the swipe: \(app.state.rawValue) (1 = not running)"); iconMenu("6-icon-swiped")
    }
    // MARK: iOS ended the app (kill -9 from the runner), so the scene session of the last start is still there
    func testKa_start() { home(); XCUIDevice.shared.press(.home); sleep(3) }
    func testKb_icon() { say("app state \(app.state.rawValue) (1 = not running)"); iconMenu("Kb-kept-session"); if field.exists { closePage("kept session") } }
    func testKc_linkWhileThePageIsOpen() {
        home(); bug.tap(); check(field.waitForExistence(timeout: 10), "the page"); app.open(URL(string: "noscroll://open/youtube")!); sleep(6)
        shot("Kc-link-over-page"); say("page open: \(field.exists), YouTube open: \(app.navigationBars["YouTube"].exists)")
        if field.exists { closePage("link over page") }; sleep(4); shot("Kc-after-close"); say("after Close: YouTube open: \(app.navigationBars["YouTube"].exists)")
        if app.navigationBars["YouTube"].exists { app.navigationBars.buttons["Done"].tap(); sleep(2) }
        app.buttons["Open Instagram"].firstMatch.exists ? app.buttons["Open Instagram"].firstMatch.tap() : app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open '")).firstMatch.tap()
        check(app.webViews.firstMatch.waitForExistence(timeout: 20), "the app still opens a service after that"); shot("Kc-end")
    }
    // MARK: hardware keyboard only, the word Sending..., and the names for the screen reader
    func gone(_ e: XCUIElement, _ what: String) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: e)
        check(XCTWaiter().wait(for: [wait], timeout: 8) == .completed, what); if field.exists { closePage("not by key") }
    }
    func open() { bug.tap(); check(field.waitForExistence(timeout: 10), "the page opens"); sleep(1) }
    /// The keyboard of the simulator (Typist) knows these keys only as signs. `.escape` ("\u{1B}") and `.return` ("\r") are not in its list, so they press nothing.
    func key(_ k: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = []) { app.typeKey(k == .escape ? "\u{241B}" : k == .return ? "\u{23CE}" : k.rawValue, modifierFlags: flags) }
    func testKeys() throws {
        home(); app.terminate(); start(["PUBLIK_REPORT_URL": "http://127.0.0.1:8791/api/report?many"]); check(bug.waitForExistence(timeout: 60), "Home")
        open(); app.typeKey(.escape, modifierFlags: []); sleep(4); say("control: .escape of XCTest closes the page: \(!field.exists)"); if !field.exists { open() }
        key(.escape); gone(field, "Escape closes the page (no field has the focus)")
        open(); field.tap(); field.typeText("Only keys, no finger."); sleep(1); key(.escape); gone(field, "Escape closes the page (the text has the focus)")
        open(); check(field.value as? String == "Only keys, no finger.", "the text stays after Escape")
        // the picture picker takes the focus, and the page gets it back
        app.buttons["Add Screenshot"].tap(); sleep(8); shot("keys-picker")
        let cancel = app.buttons["Cancel"].firstMatch, phone = UIDevice.current.userInterfaceIdiom == .phone; var how = "Cancel"
        if cancel.exists, cancel.isHittable { cancel.tap() } else if phone { how = "a tap on its X"; app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 39, dy: 144)).tap() } else { how = "Escape"; key(.escape) }
        sleep(3); shot("keys-after-picker"); say("the picker closes by \(how); the page is there: \(field.exists), hittable \(field.isHittable)")
        key(.escape); gone(field, "Escape closes the page (after the picture picker)")
        open(); field.tap(); sleep(1); key(.return); sleep(1); say("after Return: text '\((field.value as? String ?? "").replacingOccurrences(of: "\n", with: "<newline>"))'")
        check((field.value as? String ?? "").contains("\n") && field.exists, "Return in the text is still a new line")
        key(.return, .command); check(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'That is a lot of reports'")).firstMatch.waitForExistence(timeout: 20), "Command-Return sends: the server says 429"); shot("keys-failure")
        key(.escape); gone(field, "Escape closes the page (after a failure)")
        app.terminate(); start(["PUBLIK_REPORT_URL": "http://127.0.0.1:8791/api/report?slow"]); check(bug.waitForExistence(timeout: 60), "Home")
        open(); field.tap(); field.typeText("Too short"); key(.return, .command); sleep(1); check(app.buttons["Send Report"].exists && !app.buttons["Send Report"].isEnabled, "Command-Return does not send 9 characters")
        field.typeText(", and now it is long."); sleep(1); key(.return, .command); usleep(1_500_000)
        check(app.buttons["Sending..."].exists && !app.buttons["Sending..."].isEnabled, "Command-Return sends: the button says Sending..."); shot("keys-sending")
        check(app.staticTexts["Report sent"].waitForExistence(timeout: 20), "the report is sent with keys"); sleep(1); shot("keys-sent")
        guard app.staticTexts["Report sent"].exists else { return }
        key(.return); gone(app.staticTexts["Report sent"], "Return presses Done")
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }
        open(); check((field.value as? String ?? "") == "", "the text is empty after a sent report"); key(.escape); gone(field, "Escape closes the page again")
        sleep(1); check(bug.isHittable, "Home works after that")
    }
    // MARK: a finger only: the button, the icon menu, and a report from each
    func testTouch() {
        func send(_ from: String) {
            field.tap(); sleep(1); field.typeText("Sent with a finger, from \(from)."); let send = app.buttons["Send Report"]
            check(send.isEnabled && send.isHittable, "\(from): Send is on, and in sight with the keyboard"); shot("touch-\(from)-text"); send.tap()
            check(app.staticTexts["Report sent"].waitForExistence(timeout: 50), "\(from): the report is sent"); shot("touch-\(from)-sent")
            if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }; sleep(2); check(!field.exists && !app.staticTexts["Report sent"].exists, "\(from): Done closes the page")
        }
        home(); button("touch-home", open: true); open(); send("button")
        app.terminate(); sleep(2); iconMenu("touch-icon-closed"); if field.exists { send("icon-closed") }
        start(); check(bug.waitForExistence(timeout: 60), "Home"); iconMenu("touch-icon-open", cold: false); if field.exists { send("icon-open") }
    }
    // MARK: an update over 0.1.10
    func testUa_old() { post("http://127.0.0.1:8787/api/v1/installs/claim"); start(); pastWelcome(); check(!bug.exists, "the old app has no button"); shot("Ua-old"); XCUIDevice.shared.press(.home); sleep(4) } // the app stays in the background: the update then finds a kept session
    func testUb_iconIsTheFirstStart() { iconMenu("Ub-first-start-by-icon"); if field.exists { closePage("update, closed") } }
    func testUc_normalStartThenIcon() {
        start(); check(app.buttons["see details"].waitForExistence(timeout: 60), "the updated app shows Home"); button("Uc-home"); link("update, open app")
        iconMenu("Uc-icon-open", cold: false); if field.exists { closePage("update, open") }
        app.terminate(); sleep(2); iconMenu("Uc-icon-closed"); if field.exists { closePage("update, closed again") }
        app.terminate(); sleep(2); link("update, closed app")
    }
}
