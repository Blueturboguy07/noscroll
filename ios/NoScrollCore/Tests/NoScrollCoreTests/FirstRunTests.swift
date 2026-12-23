#if os(macOS)
import Foundation
import XCTest

/// These decisions are inline in the app targets. Run their Swift expressions
/// with stand-ins for screen inputs, and check the SwiftUI wiring separately.
final class FirstRunTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: ios.appendingPathComponent(path + ".swift"), encoding: .utf8)
    }

    private func between(_ text: String, _ start: String, _ end: String) throws -> String {
        let tail = text[try XCTUnwrap(text.range(of: start)).upperBound...]
        return String(tail[..<(try XCTUnwrap(tail.range(of: end))).lowerBound])
    }

    func testScreenBindings() throws {
        let welcome = try source("NoScroll/Onboarding/OnboardingScreens")
        let flow = try source("NoScroll/Onboarding/OnboardingFlow")
        let home = try source("NoScroll/Home/HomeView")
        let state = try source("NoScroll/App/AppState")
        XCTAssertTrue(flow.contains("step: Step = .welcome"))
        XCTAssertTrue(welcome.contains("action: onStart"))
        XCTAssertTrue(welcome.contains("Button(action: onStory)"))
        XCTAssertTrue(flow.contains("onContinue: { showAgeSheet = true }"))
        XCTAssertTrue(flow.contains("onConfirm: { showAgeSheet = false; go(.life) }"))
        XCTAssertTrue(flow.contains("onSkip: { showAgeSheet = false; go(.life) }"))
        XCTAssertTrue(flow.contains("WidgetsScreen(onSetUp: finish, onLater: finish)"))
        XCTAssertTrue(flow.contains("state.completeOnboarding()"))
        XCTAssertTrue(flow.contains("isPresented = false"))
        XCTAssertTrue(state.contains("needsOnboarding = false"))
        XCTAssertTrue(state.contains("com.apple.widgetkit-extension"))
        XCTAssertTrue(home.contains("if showWidgetBanner {"))
        XCTAssertTrue(home.contains("if let service = AppState.service(selection)"))
        XCTAssertTrue(home.contains("openPending(state.pendingService)"))
        XCTAssertTrue(home.contains("onChange(of: state.pendingService)"))
        XCTAssertTrue(try source("NoScroll/App/RootView").contains(".onOpenURL { state.handle(url: $0) }"))
    }

    func testActionsAndWidgetRoundTrip() throws {
        let flow = try source("NoScroll/Onboarding/OnboardingFlow")
        let home = try source("NoScroll/Home/HomeView")
        let widget = try source("NoScrollWidget/NoScrollWidget")
        let state = try source("NoScroll/App/AppState")
        let actions = try between(flow, "WelcomeScreen(", ")\n")
        let life = try between(flow, "case .life:", "case .widgets:")
        let next = try between(life, "onContinue: ", ",\n")
        let banner = try between(home, "var showWidgetBanner = ", "\n")
        let scope = try between(home, "Text(\"Works here, ", "\")")
        let link = try between(widget, ".widgetURL(", ")\n")
        let handle = try between(state, "func handle(url: URL) {", "\n    }")
        let script = """
        import Foundation
        enum Step { case welcome, scrollTime, life, widgets, home }
        enum Family { case systemSmall, systemMedium }
        struct Service { let id: String; let name: String }
        struct AppState {
            static var hasWidget = false
            static func service(_ id: String) -> String? { id }
            var tab = Step.life
            var pendingService: String?
            mutating func handle(url: URL) { \(handle) }
        }
        var step = Step.welcome
        func go(_ target: Step) { step = target }
        func finish() { step = .home }
        func welcome(onStart: () -> Void, onStory: () -> Void) {
            onStart()
            precondition(step == .home)
            step = .welcome
            onStory()
            precondition(step == .scrollTime)
        }
        welcome(\(actions))
        for installed in [false, true] {
            AppState.hasWidget = installed
            let show = \(banner)
            precondition(show == installed)
            step = .life
            let advance: () -> Void = \(next)
            advance()
            precondition(step == (installed ? .widgets : .home))
        }
        for name in ["Instagram", "YouTube", "TikTok"] {
            let service = Service(id: name.lowercased(), name: name)
            let caption = "Works here, \(scope)"
            precondition(caption == "Works here, not in the " + name + " app")
            let shown = [service]
            let family = Family.systemSmall
            let url: URL? = \(link)
            precondition(url?.absoluteString == "noscroll://open/" + service.id)
            var app = AppState()
            app.handle(url: url!)
            precondition(app.tab == .home && app.pendingService == service.id)
        }
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        process.arguments = ["-e", script]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
}
#endif
