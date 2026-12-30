#if os(macOS)
import Foundation
import XCTest

/// The first run, the widget and the home screen live in the app targets, which this host package cannot
/// import. These tests take the app's own Swift expressions and method bodies out of the source, compile them
/// against small stand-ins for the screens, and run them. They do not draw a screen or tap a real button:
/// only `testSourceWiring_readsSourceTextOnly` says which button calls which closure, and it is a text check.
final class FirstRunTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: ios.appendingPathComponent(path + ".swift"), encoding: .utf8)
    }

    private func between(_ text: String, _ start: String, _ end: String) throws -> String {
        let tail = text[try XCTUnwrap(text.range(of: start), "not found: \(start)").upperBound...]
        return String(tail[..<(try XCTUnwrap(tail.range(of: end), "not found: \(end)")).lowerBound])
    }

    private func run(_ script: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("first-run-\(UUID().uuidString).swift")
        try script.write(to: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: path) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        process.arguments = [path.path]
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        // The interpreter can stall on the shared module cache: fail, do not hang the suite.
        if done.wait(timeout: .now() + 600) == .timedOut {
            process.terminate()
            XCTFail("the Swift interpreter did not finish in 600 s", file: file, line: line)
        }
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, file: file, line: line)
    }

    /// A fresh install reaches home in two taps (welcome, then the step "Found a bug? Have an idea?" one time), stays
    /// there on the next start, and the story path still works: scroll time, age (confirm or skip), life, then widgets
    /// only when this install has one, then the step.
    func testFirstRunPaths() throws {
        let flow = try source("NoScroll/Onboarding/OnboardingFlow")
        let state = try source("NoScroll/App/AppState")
        let report = try source("NoScroll/Publik/PublikReport")
        let welcome = try between(flow, "WelcomeScreen(", ")\n")
        let scroll = try between(try between(flow, "case .scrollTime:", "case .life:"), "onContinue: ", ",\n")
        let confirm = try between(flow, "onConfirm: ", ",\n")
        let skip = try between(flow, "onSkip: ", "\n")
        let life = try between(try between(flow, "case .life:", "case .widgets:"), "onContinue: ", ",\n")
        let widgets = try between(try between(flow, "case .widgets:", "if showAgeSheet"), "WidgetsScreen(", ")\n")
        let finish = try between(flow, "private func finish() {", "\n    }")
        let openHome = try between(flow, "private func openHome() {", "\n    }")
        let feedback = try between(flow, "FeedbackStep { send in", "\n                }\n")
        let stepKey = try between(report, "let stepKey = ", "\n")
        let stepDue = try between(report, "static var stepDue: Bool {", "}\n")
        let stepSeen = try between(report, "static func stepSeen() {", "\n    }")
        let complete = try between(state, "func completeOnboarding() {", "\n    }")
        let key = try between(state, "let onboardedKey = ", "\n")
        let needs = try between(state, "needsOnboarding = !", "\n")
        try run("""
        final class UserDefaults {
            nonisolated(unsafe) static let standard = UserDefaults()
            var values: [String: Bool] = [:]
            func set(_ value: Bool, forKey key: String) { values[key] = value }
            func bool(forKey key: String) -> Bool { values[key] ?? false }
        }
        enum Step { case welcome, scrollTime, life, widgets, feedback }
        enum PublikReport {
            static let stepKey = \(stepKey)
            nonisolated(unsafe) static var stepClosed = false
            nonisolated(unsafe) static var opened = false
            static var stepDue: Bool { \(stepDue) }
            static func stepSeen() { \(stepSeen) }
            static func present() { opened = true }
        }
        struct AppState {
            nonisolated(unsafe) static var hasWidget = false
            let onboardedKey = \(key)
            var needsOnboarding = true
            mutating func completeOnboarding() { \(complete) }
            static func freshNeedsOnboarding() -> Bool { !\(needs) }
        }
        var state = AppState()
        var isPresented = true
        var step = Step.welcome
        var showAgeSheet = false
        func go(_ next: Step) { step = next }
        func openHome() { \(openHome) }
        func finish() { \(finish) }
        func press(send: Bool) {
            let close: (Bool) -> Void = { send in \(feedback) }
            PublikReport.stepSeen(); close(send)
        }
        func reset() {
            UserDefaults.standard.values = [:]
            PublikReport.stepClosed = false; PublikReport.opened = false
            state = AppState(); isPresented = true; step = .welcome; showAgeSheet = false
        }
        func home() -> Bool { !isPresented && !state.needsOnboarding && !AppState.freshNeedsOnboarding() }
        func welcome(onStart: () -> Void, onStory: () -> Void, story: Bool) { story ? onStory() : onStart() }
        func widgetsScreen(onSetUp: () -> Void, onLater: () -> Void, later: Bool) { later ? onLater() : onSetUp() }

        reset()
        precondition(AppState.freshNeedsOnboarding(), "a fresh install starts with the first run")
        welcome(\(welcome), story: false)
        precondition(step == .feedback && isPresented && AppState.freshNeedsOnboarding(), "the feedback step comes before home")
        press(send: false)
        precondition(home() && !PublikReport.opened, "Got It reaches home")
        PublikReport.stepClosed = false // the next start
        precondition(!PublikReport.stepDue, "the feedback step comes one time")
        state = AppState(); isPresented = true; step = .welcome
        welcome(\(welcome), story: false)
        precondition(home(), "with the step seen, one tap reaches home")
        reset()
        welcome(\(welcome), story: false)
        press(send: true)
        precondition(home() && PublikReport.opened && !PublikReport.stepDue, "Send Feedback opens the report page over home")

        for hasWidget in [false, true] {
            for skipAge in [false, true] {
                for later in [false, true] {
                    AppState.hasWidget = hasWidget
                    reset()
                    welcome(\(welcome), story: true)
                    precondition(step == .scrollTime && isPresented, "the story starts")
                    let next: () -> Void = \(scroll)
                    next()
                    precondition(showAgeSheet, "age is asked")
                    let confirm: () -> Void = \(confirm)
                    let skip: () -> Void = \(skip)
                    skipAge ? skip() : confirm()
                    precondition(step == .life && !showAgeSheet, "life is shown")
                    let after: () -> Void = \(life)
                    after()
                    if hasWidget {
                        precondition(step == .widgets && isPresented, "the widget step is shown")
                        widgetsScreen(\(widgets), later: later)
                    } else {
                        precondition(step != .widgets, "no widget step without a widget")
                    }
                    precondition(step == .feedback && isPresented, "the feedback step is the last page")
                    press(send: false)
                    precondition(home(), "the story ends at home")
                }
            }
        }
        """)
    }

    /// No widget banner without a widget: run the app's own look into its plug-ins folder against real folders.
    func testWidgetDetectionAndBanner() throws {
        let state = try source("NoScroll/App/AppState")
        let home = try source("NoScroll/Home/HomeView")
        let body = try between(state, "static let hasWidget: Bool = {", "\n    }()")
            .replacingOccurrences(of: "Bundle.main.builtInPlugInsURL", with: "plugIns")
        let banner = try between(home, "var showWidgetBanner = ", "\n")
        try run("""
        import Foundation
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func folder(_ name: String, _ points: [String]) -> URL {
            let dir = root.appendingPathComponent(name)
            try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, point) in points.enumerated() {
                let part = dir.appendingPathComponent("Part\\(i).appex")
                try! FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
                let plist: NSDictionary = ["CFBundleIdentifier": "t.part\\(i)", "NSExtension": ["NSExtensionPointIdentifier": point]]
                plist.write(to: part.appendingPathComponent("Info.plist"), atomically: true)
            }
            return dir
        }
        func detect(_ plugIns: URL?) -> Bool { \(body) }
        let widget = "com.apple.widgetkit-extension"
        let shield = "com.apple.ManagedSettingsUI.shield-configuration-service"
        let monitor = "com.apple.deviceactivity.monitor-extension"
        precondition(!detect(nil), "no plug-ins folder")
        precondition(!detect(root.appendingPathComponent("missing")), "missing folder")
        precondition(!detect(folder("empty", [])), "empty folder")
        precondition(!detect(folder("others", [shield, monitor])), "other extensions only")
        precondition(detect(folder("only", [widget])), "widget")
        precondition(detect(folder("mixed", [shield, widget, monitor])), "widget among others")
        enum AppState { nonisolated(unsafe) static var hasWidget = false }
        for installed in [false, true] {
            AppState.hasWidget = installed
            let shown = \(banner)
            precondition(shown == installed, "banner follows the widget")
        }
        """)
    }

    /// WidgetKit ends the widget extension on a formatted (interpolated) gallery name or description.
    func testWidgetGalleryTextsAreNotFormatted() throws {
        let widget = try source("NoScrollWidget/NoScrollWidget")
        for call in [".configurationDisplayName(", ".description("] {
            XCTAssertFalse(try between(widget, call, "\n").contains("\\("), "formatted text in \(call)")
        }
    }

    /// The home sentence names the selected service. The small widget's link, run through the app's own URL
    /// handling and the home screen's own opening code, opens that service inside NoScroll.
    func testCaptionAndSmallWidget() throws {
        let home = try source("NoScroll/Home/HomeView")
        let widget = try source("NoScrollWidget/NoScrollWidget")
        let state = try source("NoScroll/App/AppState")
        let caption = try between(home, "Text(\"Works here, ", "\")")
        let link = try between(widget, ".widgetURL(", ")\n")
        let handle = try between(state, "func handle(url: URL) {", "\n    }")
        let open = try between(home, "private func openPending(_ id: String?) {", "\n    }")
        try run("""
        import Foundation
        enum Family { case systemSmall, systemMedium, systemLarge }
        enum Tab { case sleep, home, you }
        struct Service { let id: String; let name: String }
        let services = [("instagram", "Instagram"), ("youtube", "YouTube"), ("tiktok", "TikTok"),
                        ("facebook", "Facebook"), ("linkedin", "LinkedIn")].map { Service(id: $0.0, name: $0.1) }
        // The app closes the feedback step first (PublikReport.swift), then it opens the service.
        nonisolated(unsafe) var steppedAside = 0
        enum PublikReport { static func stepAside(then: () -> Void) { steppedAside += 1; then() } }
        struct AppState {
            static func service(_ id: String) -> Service? { services.first { $0.id == id } }
            var tab = Tab.you
            var pendingService: String?
            mutating func handle(url: URL) { \(handle) }
        }
        var state = AppState()
        var selection = "instagram"
        var openService: Service?
        func openPending(_ id: String?) { \(open) }
        for service in services {
            precondition("Works here, \(caption)" == "Works here, not in the " + service.name + " app", "caption")
            let shown = [service]
            var family = Family.systemSmall
            let url: URL? = \(link)
            state = AppState(); selection = "instagram"; openService = nil
            steppedAside = 0
            state.handle(url: url!)
            precondition(steppedAside == 1, "the feedback step goes away before " + service.id + " opens")
            openPending(state.pendingService)
            precondition(state.tab == .home && selection == service.id, "widget selects " + service.id)
            precondition(openService?.id == service.id && state.pendingService == nil, "widget opens " + service.id)
            for other in [Family.systemMedium, .systemLarge] {
                family = other
                let none: URL? = \(link)
                precondition(none == nil, "larger widgets use the link of each tile")
            }
        }
        """)
    }

    /// NOT A TEST OF BEHAVIOUR: reads source text. It only guards which button and view calls what.
    func testSourceWiring_readsSourceTextOnly() throws {
        let welcome = try source("NoScroll/Onboarding/OnboardingScreens")
        let home = try source("NoScroll/Home/HomeView")
        XCTAssertTrue(try between(welcome, "PrimaryButton(", ".padding").contains("action: onStart"))
        XCTAssertTrue(try between(welcome, "Button(action: onStory) {", ".buttonStyle").contains("See what scrolling costs you"))
        XCTAssertTrue(home.contains("if showWidgetBanner {"))
        XCTAssertTrue(home.contains("openPending(state.pendingService)"))
        XCTAssertTrue(home.contains("onChange(of: state.pendingService)"))
    }
}
#endif
