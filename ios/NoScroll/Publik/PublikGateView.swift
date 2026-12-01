import SafariServices
import SwiftUI
import UIKit
import WebKit

/// The UI of the publik gate (Publik.swift): draws each Publik.Screen and returns the button pressed.
/// From publikhq.com/sdk/publik.swift.md and publik.rn.md, for iOS: Sign in with publik runs INSIDE the app.
/// signIn(_:) shows publik's /embed/claim/<code> page in the app's own web view (PublikSignInController, in a
/// sheet). No browser and no browser sheet opens. The sheet closes when the page reaches /embed/done.
/// It also holds the publik rows of Settings: sign in (optional mode), sign out, delete account, usage counting.
@MainActor
final class PublikGateModel: ObservableObject, PublikGateUI {
    struct BrowserPage: Identifiable { let id = UUID(); let url: URL }

    @Published var screen: Publik.Screen?
    /// Sign in with publik inside the app: publik's sign-in page in the app's web view, or nil.
    @Published var signInPage: BrowserPage?
    private var signInEnd: CheckedContinuation<String, Never>?
    /// True once the person is signed in to publik on this device.
    @Published private(set) var signedIn = false
    /// The publik handle, for "Signed in as" in Settings.
    @Published private(set) var handle: String?
    /// The account email, when GET /wallet gives one: Settings shows "Signed in as <email>".
    @Published private(set) var email: String?
    /// Optional mode: the Sign in with publik sheet (Settings) is open.
    @Published var signInSheet = false
    /// Delete account, step 3: publik's delete page in the in-app browser.
    @Published var deletePage: BrowserPage?
    /// The Settings switch for usage counting (consent.json).
    @Published var usageCounting = Publik.usageConsent {
        didSet { Publik.usageConsent = usageCounting }
    }
    /// A button was pressed and the gate is checking (for example Retry): the buttons show a spinner and do not take taps.
    @Published private(set) var busy = false
    private var busySince: Date?
    private var pick: CheckedContinuation<String?, Never>?
    private var pickID: UUID?
    private var runID: UUID?
    #if PUBLIK_TEST_HOOKS
    /// The PUBLIK_TEST_PRESS hook: the button it names is pressed once, by itself (CI: the layout check after sign-in).
    private var testPress = Publik.hook("PUBLIK_TEST_PRESS")
    #endif

    let mode = Publik.gateMode
    /// Required mode: Sign in with publik stands in front of the app until sign-in. Optional mode: never.
    var showsWall: Bool { mode == .required && !signedIn }

    /// Runs the gate (the gate view's .task). Ends at sign-in, or when the view goes away (optional mode: the sheet closed).
    func run() async {
        #if PUBLIK_TEST_HOOKS
        PublikProof.start()
        #endif
        guard !signedIn else { signInSheet = false; return }
        let id = UUID()
        runID = id
        let result = await Publik.ensureSignedIn(self)
        guard runID == id else { return } // a newer run took over
        runID = nil
        // Close the sign-in sheet and wait until its dismissal is complete. Only then does the app's own
        // screen replace the gate: a swap during a dismissal gave that screen no safe area (the title went
        // under the Dynamic Island).
        endSignIn("closed")
        await waitUntilBrowserIsGone()
        busy = false
        busySince = nil
        guard let result else { screen = nil; return }
        handle = result.wallet.handle
        email = result.wallet.email
        signedIn = true
        signInSheet = false
        #if PUBLIK_TEST_HOOKS
        PublikProof.event("gate-passed mode=\(mode.rawValue)")
        #endif
    }

    /// Waits (at most 3 s) until no window shows the sign-in view and no presentation or dismissal is in progress.
    private func waitUntilBrowserIsGone() async {
        for _ in 0..<60 {
            if !Self.browserOrTransitionOnScreen() { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private static func browserOrTransitionOnScreen() -> Bool {
        func hasBrowser(_ vc: UIViewController) -> Bool { vc is PublikSignInController || vc.children.contains(where: hasBrowser) }
        let roots = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap(\.rootViewController)
        for root in roots {
            var vc: UIViewController? = root
            while let v = vc {
                if hasBrowser(v) || v.isBeingPresented || v.isBeingDismissed || v.transitionCoordinator != nil { return true }
                vc = v.presentedViewController
            }
        }
        return false
    }

    /// Optional mode, at launch (RootView's .task): no wall. A device that is signed in starts usage counting.
    func resume() async {
        guard mode == .optional, !signedIn else { return }
        if let w = await Publik.resume() {
            handle = w.handle
            email = w.email
            signedIn = true
        }
    }

    /// Settings > Sign out. Required mode then shows Sign in with publik again.
    func signOut() {
        Publik.signOut()
        handle = nil
        email = nil
        screen = nil
        signedIn = false
    }

    /// Settings > Delete account (after the dialog, step 1). Step 2: sign out and delete the publik data on
    /// this device. Step 3: open publik's delete page in the in-app browser. finishDelete() runs when it closes.
    func deleteAccount() {
        Publik.deleteLocalData()
        handle = nil
        email = nil
        deletePage = BrowserPage(url: Publik.deleteAccountURL)
    }

    /// The delete page closed: the device is signed out (required mode: Sign in with publik shows again).
    func finishDelete() {
        screen = nil
        signedIn = false
    }

    func show(_ s: Publik.Screen) async -> String? {
        if Task.isCancelled { return nil }
        // After a press, keep the spinner for at least 0.6 s, so a quick answer (offline: at once) is still seen as a check.
        if let since = busySince {
            let left = 0.6 - Date().timeIntervalSince(since)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            if Task.isCancelled { return nil }
        }
        busy = false
        busySince = nil
        let id = UUID()
        #if PUBLIK_TEST_HOOKS
        PublikProof.event("gate-screen id=\(s.id) buttons=\(s.buttons.map { $0.action }.joined(separator: ","))")
        if let action = testPress, s.buttons.contains(where: { $0.action == action }) {
            testPress = nil
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if self.pickID == id {
                    PublikProof.event("gate-press \(action) (PUBLIK_TEST_PRESS: the action of the screen's own button)")
                    self.press(action)
                }
            }
        }
        #endif
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in pick?.resume(returning: nil); screen = s; pick = c; pickID = id }
        } onCancel: {
            Task { @MainActor in if self.pickID == id { self.press(nil) } }
        }
    }

    func press(_ action: String?) {
        guard !busy || action == nil else { return } // one check at a time
        pick?.resume(returning: action)
        pick = nil
        pickID = nil
        if action == nil { screen = nil; busy = false; busySince = nil } else { busy = true; busySince = Date() }
    }

    /// Sign in with publik inside the app: the sheet shows `embedURL` in PublikSignInController. Returns "done" when
    /// the page reached /embed/done, "closed" when the person closed the sheet (or the gate stopped). No browser opens.
    func signIn(_ embedURL: URL) async -> String {
        if Task.isCancelled { return "closed" }
        #if PUBLIK_TEST_HOOKS
        PublikProof.event("signin-open \(PublikProof.masked(embedURL))")
        #endif
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                signInEnd?.resume(returning: "closed")
                signInEnd = c
                signInPage = BrowserPage(url: embedURL)
            }
        } onCancel: {
            Task { @MainActor in self.endSignIn("closed") }
        }
    }

    /// The sheet went away. A swipe down: SwiftUI set signInPage to nil, so this is "closed". After "done" or Close the
    /// continuation is used already, and a newer sign-in (signInPage set again) stays open.
    func signInSheetDismissed() {
        if signInPage == nil { endSignIn("closed") }
    }

    /// The sign-in view ended: "done" (/embed/done) or "closed" (Close, a swipe down, or the gate stopped). Closes the sheet.
    func endSignIn(_ result: String) {
        let c = signInEnd
        #if PUBLIK_TEST_HOOKS
        if c != nil { PublikProof.event("signin-end \(result)") }
        #endif
        signInEnd = nil
        signInPage = nil
        c?.resume(returning: result)
    }
}

/// Sign in with publik: the first screen of the app in required mode, a sheet from Settings in optional mode.
/// It shows the title, the body, the note and one button for each of the screen's buttons, and runs the gate in its .task.
struct PublikGateView: View {
    @ObservedObject var model: PublikGateModel

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                if let s = model.screen {
                    VStack(spacing: 14) {
                        Text(s.title)
                            .font(Theme.display(34))
                            .foregroundStyle(Theme.ink)
                        Text(s.body)
                            .font(Theme.body(17))
                            .foregroundStyle(Theme.inkSoft)
                        if let note = s.note {
                            Text(note)
                                .font(Theme.body(15, .semibold))
                                .foregroundStyle(Theme.ink)
                        }
                    }
                    .multilineTextAlignment(.center)
                    Spacer()
                    VStack(spacing: 10) {
                        ForEach(Array(s.buttons.enumerated()), id: \.offset) { index, button in
                            if index == 0 {
                                // While the gate checks (for example after Retry), the first button shows a spinner.
                                PrimaryButton(title: button.label, busy: model.busy) { model.press(button.action) }
                            } else {
                                SecondaryButton(title: button.label, outlined: true) { model.press(button.action) }
                                    .disabled(model.busy)
                            }
                        }
                        // Consent for usage counting (App Store guideline 5.1.1(ii)). The switch is in Settings,
                        // which opens only after sign-in, so the words say "later".
                        Text("After you sign in, \(Publik.appName) tells publik when it opens. You can turn this off later in Settings.")
                            .font(Theme.body(13))
                            .foregroundStyle(Theme.inkSoft)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                } else {
                    ProgressView().tint(Theme.ink)
                    Text("Checking your sign-in…")
                        .font(Theme.body(15))
                        .foregroundStyle(Theme.inkSoft)
                        .padding(.top, 12)
                    Spacer()
                }
                if model.mode == .optional {
                    // Optional mode: the app works without publik, so the sheet always has a way out.
                    Button { model.signInSheet = false } label: {
                        Text("Not now")
                            .font(Theme.body(17, .semibold))
                            .foregroundStyle(Theme.inkSoft)
                            .tapTarget()
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        // Sign in with publik inside the app. A swipe down closes it like Close ("closed").
        .sheet(item: $model.signInPage, onDismiss: { model.signInSheetDismissed() }) { page in
            PublikSignInView(url: page.url, origin: Publik.origin) { result in model.endSignIn(result) }
                .ignoresSafeArea(edges: .bottom)
        }
        .task { await model.run() }
    }
}

/// PublikSignInController in SwiftUI.
struct PublikSignInView: UIViewControllerRepresentable {
    let url: URL
    let origin: String
    let end: (String) -> Void

    func makeUIViewController(context: Context) -> PublikSignInController { PublikSignInController(url: url, origin: origin, end: end) }
    func updateUIViewController(_ controller: PublikSignInController, context: Context) {}
}

/// Sign in with publik inside the app: publik's sign-in page (/embed/claim/<code>) in a WKWebView. No browser opens.
/// - The web view keeps nothing: a non-persistent data store (no cookie or session of publik stays on the iPhone).
/// - It loads only publik pages in the main frame (PublikLinks.signInMayLoad), opens no new window, and never hands a
///   link to another app or to a browser: a refused link goes nowhere.
/// - It ends with "done" when the page has loaded a path that starts with /embed/done, and with "closed" when the
///   person taps Close.
final class PublikSignInController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let url: URL
    private let origin: String
    private let end: (String) -> Void
    private var reachedDone = false
    private var ended = false
    private let paper = UIColor(red: 0xF7 / 255, green: 0xEF / 255, blue: 0xE0 / 255, alpha: 1)
    private let ink = UIColor(red: 0x14 / 255, green: 0x14 / 255, blue: 0x14 / 255, alpha: 1)
    private let inkSoft = UIColor(red: 0x6B / 255, green: 0x66 / 255, blue: 0x5B / 255, alpha: 1)
    private lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // nothing is kept after the sheet closes
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.dataDetectorTypes = [] // no tap on a number or an address opens another app
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsLinkPreview = false // no long-press preview with "Open in Safari"
        view.isOpaque = false
        view.backgroundColor = paper
        view.accessibilityIdentifier = "publik-signin-web"
        return view
    }()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let problem = UILabel()
    private let tryAgain = UIButton(type: .system)
    #if PUBLIK_TEST_HOOKS
    // The PUBLIK_PROOF hook (see PublikProof below): the command poll, the next command number, one command at a time,
    // and the step that runs after the done page was probed.
    private var proofPoll: Task<Void, Never>?
    private var proofNext = 1
    private var proofBusy = false
    private var proofSawSafari = false
    private var proofThen: (() -> Void)?
    #endif

    init(url: URL, origin: String, end: @escaping (String) -> Void) {
        self.url = url
        self.origin = origin
        self.end = end
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = paper

        let title = UILabel()
        title.text = "Sign in with publik"
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textColor = ink
        title.accessibilityTraits = .header

        let close = UIButton(type: .system)
        close.setTitle("Close", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        close.tintColor = ink
        close.accessibilityIdentifier = "publik-signin-close"
        close.addAction(UIAction { [weak self] _ in self?.finish("closed") }, for: .touchUpInside)

        let bar = UIView()
        let line = UIView()
        line.backgroundColor = inkSoft.withAlphaComponent(0.25)

        problem.text = "publik is not reachable. Check your connection."
        problem.font = .systemFont(ofSize: 17, weight: .medium)
        problem.textColor = ink
        problem.numberOfLines = 0
        problem.textAlignment = .center
        tryAgain.setTitle("Try again", for: .normal)
        tryAgain.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        tryAgain.tintColor = ink
        tryAgain.addAction(UIAction { [weak self] _ in self?.load() }, for: .touchUpInside)
        problem.isHidden = true
        tryAgain.isHidden = true
        spinner.color = ink
        spinner.hidesWhenStopped = true

        for v in [bar, title, close, line, webView, spinner, problem, tryAgain] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        bar.addSubview(title)
        bar.addSubview(close)
        for v in [bar, line, webView, spinner, problem, tryAgain] as [UIView] { view.addSubview(v) }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.topAnchor),
            bar.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 52),
            title.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 20),
            title.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -12),
            close.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
            close.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            line.topAnchor.constraint(equalTo: bar.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 0.5),
            webView.topAnchor.constraint(equalTo: line.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            spinner.topAnchor.constraint(equalTo: webView.topAnchor, constant: 48),
            problem.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 28),
            problem.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -28),
            problem.topAnchor.constraint(equalTo: webView.topAnchor, constant: 48),
            tryAgain.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tryAgain.topAnchor.constraint(equalTo: problem.bottomAnchor, constant: 12),
            tryAgain.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        load()
        #if PUBLIK_TEST_HOOKS
        proofStart()
        #endif
    }

    private func load() {
        problem.isHidden = true
        tryAgain.isHidden = true
        webView.isHidden = false
        spinner.startAnimating()
        webView.load(URLRequest(url: url))
    }

    private func finish(_ result: String) {
        guard !ended else { return }
        ended = true
        #if PUBLIK_TEST_HOOKS
        proofPoll?.cancel()
        proofPoll = nil
        #endif
        webView.stopLoading()
        end(result)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = action.request.url else { return decisionHandler(.cancel) }
        // targetFrame nil: a link that asks for a new window. It loads in this view when it is a publik page.
        guard let frame = action.targetFrame else {
            #if PUBLIK_TEST_HOOKS
            PublikProof.event("nav-new-window \(PublikProof.masked(target)) \(PublikLinks.isPublikPage(target, origin: origin) ? "loaded-here" : "refused")")
            #endif
            if PublikLinks.isPublikPage(target, origin: origin) { webView.load(action.request) }
            return decisionHandler(.cancel)
        }
        if frame.isMainFrame, PublikLinks.isEmbedDone(target, origin: origin) { reachedDone = true }
        let allow = PublikLinks.signInMayLoad(target, mainFrame: frame.isMainFrame, origin: origin)
        #if PUBLIK_TEST_HOOKS
        if frame.isMainFrame { PublikProof.event("nav-request \(PublikProof.masked(target)) \(allow ? "allowed" : "refused")") }
        #endif
        decisionHandler(allow ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spinner.stopAnimating()
        // After the done page loaded: the device was linked before the page moved there.
        let done = reachedDone || webView.url.map({ PublikLinks.isEmbedDone($0, origin: origin) }) == true
        #if PUBLIK_TEST_HOOKS
        PublikProof.event("nav-finish \(PublikProof.masked(webView.url))")
        if done && PublikProof.on {
            // The proof reads the done page (no plan, no price) before the view closes: at most 3 s later.
            proofAtDone { [weak self] in self?.finish("done") }
            return
        }
        #endif
        if done { finish("done") }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        let e = error as NSError
        #if PUBLIK_TEST_HOOKS
        PublikProof.event("nav-fail domain=\(e.domain) code=\(e.code)")
        #endif
        // A load this view refused (a link that is not publik), or a load that a newer one replaced (for example the
        // move to /embed/done): nothing to show, the newer load goes on.
        if (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) || (e.domain == WKError.errorDomain && e.code == 102) { return }
        spinner.stopAnimating()
        if reachedDone { return finish("done") } // the done page did not load, but the device was linked before the move there
        webView.isHidden = true
        problem.isHidden = false
        tryAgain.isHidden = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if !ended { load() }
    }

    #if PUBLIK_TEST_HOOKS
    // MARK: The PUBLIK_PROOF hook (test builds only; see PublikProof)

    /// Says which view shows the page, then runs the proof's commands (cmd-<n>.js) one at a time until the view ends.
    private func proofStart() {
        guard PublikProof.on else { return }
        PublikProof.event("signin-view controller=PublikSignInController web-view=\(webView.accessibilityIdentifier ?? "none") persistent-store=\(webView.configuration.websiteDataStore.isPersistent)")
        proofPoll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                self.proofTick()
            }
        }
    }

    private func proofTick() {
        if !proofSawSafari && Self.proofSafariSheetOnScreen() {
            proofSawSafari = true
            PublikProof.event("safari-sheet-on-screen")
        }
        guard !proofBusy, !ended else { return }
        let file = PublikProof.dir.appendingPathComponent("cmd-\(proofNext).js")
        guard let body = try? String(contentsOf: file, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: file)
        let n = proofNext
        proofNext += 1
        proofBusy = true
        proofRun(body) { [weak self] result in
            try? Data(result.utf8).write(to: PublikProof.dir.appendingPathComponent("res-\(n).json"), options: .atomic)
            self?.proofBusy = false
        }
    }

    /// Runs `body` in this view's page as the body of an async function. The answer is the string it returns, or {"error": ...}.
    private func proofRun(_ body: String, _ done: @escaping (String) -> Void) {
        webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
            switch result {
            case .success(let value): done((value as? String) ?? PublikProof.errorJSON("the script returned no string"))
            case .failure(let error):
                let e = error as NSError
                done(PublikProof.errorJSON((e.userInfo["WKJavaScriptExceptionMessage"] as? String) ?? "\(e.domain) \(e.code)"))
            }
        }
    }

    /// At /embed/done: runs at-done.js (when the proof wrote one) on the done page, writes res-done.json, then `then`.
    private func proofAtDone(_ then: @escaping () -> Void) {
        let file = PublikProof.dir.appendingPathComponent("at-done.js")
        guard let body = try? String(contentsOf: file, encoding: .utf8) else { return then() }
        try? FileManager.default.removeItem(at: file)
        proofThen = then
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self?.proofThenOnce()
        }
        proofRun(body) { [weak self] result in
            try? Data(result.utf8).write(to: PublikProof.dir.appendingPathComponent("res-done.json"), options: .atomic)
            PublikProof.event("done-page-read")
            self?.proofThenOnce()
        }
    }

    private func proofThenOnce() {
        let then = proofThen
        proofThen = nil
        then?()
    }

    /// True when any window shows an SFSafariViewController (Sign in with publik must never use one).
    private static func proofSafariSheetOnScreen() -> Bool {
        func has(_ vc: UIViewController) -> Bool {
            if vc is SFSafariViewController { return true }
            if vc.children.contains(where: { has($0) }) { return true }
            if let presented = vc.presentedViewController { return has(presented) }
            return false
        }
        let roots = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap(\.rootViewController)
        return roots.contains(where: { has($0) })
    }
    #endif

    // MARK: WKUIDelegate

    /// No new window, and never the system browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let target = action.request.url, PublikLinks.isPublikPage(target, origin: origin) { webView.load(action.request) }
        return nil
    }
}

/// SFSafariViewController in SwiftUI: Settings' publik pages (help, privacy, delete account) and the source code.
/// Sign in with publik never uses it.
struct PublikBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

#if PUBLIK_TEST_HOOKS
/// The PUBLIK_PROOF hook: test builds only (the PUBLIK_TEST_HOOKS flag). The App Store build has none of it.
/// .github/scripts/prod-signin-proof.cjs uses it to run Sign in with publik against production in the Simulator.
/// With PUBLIK_PROOF=1 (environment or launch argument), the app:
///   - writes one line for each step of the gate and of the sign-in view to <app container>/tmp/publik-proof/events.log,
///     and prints it as "publik-proof: <line>": the gate screen and its buttons, the button pressed, the sign-in page
///     opened, each main-frame page of the sign-in view (scheme, host and path; the claim code is masked), the end of
///     the sign-in, the gate passing, the app going to the background, and an SFSafariViewController on screen;
///   - runs cmd-<n>.js from that folder (n = 1, 2, ...) in the sign-in view's page as the body of an async function and
///     writes the string it returns to res-<n>.json; at /embed/done it runs at-done.js (if any) to res-done.json first.
/// It never prints or writes a page's text, a field's value, a key or a claim code.
enum PublikProof {
    static let on = Publik.hook("PUBLIK_PROOF") == "1"
    /// A long literal, so `strings` finds it in a build that has the hook (and the store-build check finds none).
    static let marker = "PUBLIK_PROOF hook: on (test builds only)"
    static let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("publik-proof", isDirectory: true)
    nonisolated(unsafe) private static var started = false
    nonisolated(unsafe) private static var observers: [NSObjectProtocol] = []

    /// Once (the gate's first run): the folder, and an event when the app leaves the foreground (another app opened).
    static func start() {
        guard on, !started else { return }
        started = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let center = NotificationCenter.default
        let watch: [(Notification.Name, String)] = [(UIApplication.didEnterBackgroundNotification, "app-background"),
                                                     (UIApplication.willResignActiveNotification, "app-resign-active"),
                                                     (UIApplication.didBecomeActiveNotification, "app-active")]
        for (name, text) in watch {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in PublikProof.event(text) })
        }
        event(marker)
    }

    static func event(_ text: String) {
        guard on else { return }
        if !started { start() }
        print("publik-proof: \(text)")
        fflush(stdout)
        let line = Data("\(ISO8601DateFormatter().string(from: Date())) \(text)\n".utf8)
        let file = dir.appendingPathComponent("events.log")
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        } else {
            try? line.write(to: file)
        }
    }

    /// scheme://host[:port]/path, with the claim code of /embed/claim/<code> masked; no query and no fragment.
    static func masked(_ url: URL?) -> String {
        guard let url else { return "none" }
        let path = url.path.hasPrefix("/embed/claim/") ? "/embed/claim/<code>" : url.path
        return "\(url.scheme ?? "none")://\(url.host ?? "")\(url.port.map { ":\($0)" } ?? "")\(path)"
    }

    static func errorJSON(_ message: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data("{\"error\":\"unknown\"}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
