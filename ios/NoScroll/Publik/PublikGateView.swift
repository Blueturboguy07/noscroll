import AuthenticationServices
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
        if let action = testPress, s.buttons.contains(where: { $0.action == action }) {
            testPress = nil
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if self.pickID == id { self.press(action) }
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
            .readableWidth(480)
        }
        // A person who cannot sign in can report that. The sheet from Settings (optional mode) has no button.
        .publikBugButton(show: model.mode == .required)
        .onAppear { PublikReport.page("Sign in") }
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
    /// The view goes away (for example the gate stopped): a sign-in sheet that is still open closes too.
    static func dismantleUIViewController(_ controller: PublikSignInController, coordinator: ()) { controller.cancelSheet() }
}

/// Sign in with publik inside the app: publik's sign-in page (/embed/claim/<code>) in a WKWebView. No browser opens.
/// - The web view keeps nothing: a non-persistent data store (no cookie or session of publik stays on the iPhone).
/// - It loads only publik pages in the main frame (PublikLinks.signInMayLoad), opens no new window, and never hands a
///   link to another app or to a browser: a refused link goes nowhere.
/// - Google and GitHub (0.1.8): the page has `?signin=sheet&cb=noscroll://publik-signin-done`, so publik shows
///   "Continue with Google" and "Continue with GitHub". A press moves the page to publik-signin://oauth?url=…; this
///   view cancels that move and opens the address in the system sign-in sheet (ASWebAuthenticationSession), only
///   when it is publik's /signin-popup page (PublikLinks.signInSheetURL). The page waits for the result by itself.
///   When the sheet ends (Continue, or Cancel), nothing else changes here: the page goes on, or the person uses its
///   own Cancel or Close.
/// - It ends with "done" when the page has loaded a path that starts with /embed/done, and with "closed" when the
///   person taps Close.
final class PublikSignInController: UIViewController, WKNavigationDelegate, WKUIDelegate, ASWebAuthenticationPresentationContextProviding {
    /// The app's own URL scheme (Info.plist CFBundleURLSchemes): publik's page ends the sign-in sheet with a move to
    /// noscroll://publik-signin-done.
    static let sheetCallbackScheme = "noscroll"
    private let url: URL
    private let origin: String
    private let end: (String) -> Void
    private var reachedDone = false
    private var ended = false
    /// The system sign-in sheet for Google or GitHub, while it is open, and its id (an old sheet's end changes nothing).
    private var sheet: ASWebAuthenticationSession?
    private var sheetID: UUID?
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

    init(url: URL, origin: String, end: @escaping (String) -> Void) {
        // Ask publik for the Google and GitHub buttons: this view opens them in the system sign-in sheet.
        self.url = PublikLinks.embedClaimURLWithSignInSheet(url, callbackScheme: Self.sheetCallbackScheme)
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
        webView.stopLoading()
        guard sheet != nil else { return end(result) }
        // The page ended the sign-in while the sign-in sheet is still open: close the sheet first, and close this
        // view only after the sheet has gone (a dismissal during another one can leave this view on the screen).
        cancelSheet()
        endAfterSheet(result, tries: 0)
    }

    private func endAfterSheet(_ result: String, tries: Int) {
        if tries >= 40 || !sheetOnScreen() { return end(result) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.endAfterSheet(result, tries: tries + 1) }
    }

    /// True while a screen above this view, or a presentation or dismissal, is still on this view's window.
    private func sheetOnScreen() -> Bool {
        guard let window = view.window, var top = window.rootViewController else { return false }
        if top.isBeingPresented || top.isBeingDismissed { return true }
        while let next = top.presentedViewController {
            if next.isBeingPresented || next.isBeingDismissed { return true }
            top = next
        }
        var mine: UIViewController = self
        while let up = mine.parent { mine = up }
        return top !== mine
    }

    // MARK: The system sign-in sheet (Google and GitHub)

    /// Opens publik's /signin-popup page in the system sign-in sheet. It shares the Safari sign-in of the iPhone
    /// (prefersEphemeralWebBrowserSession = false), so a person who is signed in to Google there signs in faster.
    /// It ends at noscroll://publik-signin-done (publik's Continue) or when the person cancels it. Either way this view
    /// changes nothing: the page in it asks publik for the result by itself.
    private func openSheet(_ page: URL) {
        cancelSheet() // one sheet at a time
        let id = UUID()
        let onEnd: ASWebAuthenticationSession.CompletionHandler = { [weak self] callback, error in
            DispatchQueue.main.async {
                #if PUBLIK_TEST_HOOKS
                if let callback {
                    print("publik-sheet: ended at \(callback.scheme ?? "")://\(callback.host ?? "")")
                } else {
                    let e = error as NSError?
                    print("publik-sheet: ended without the callback (\(e?.domain ?? "") \(e?.code ?? 0))")
                }
                #endif
                // Continue (the callback) or Cancel: nothing else changes. The page in this view goes on by itself.
                guard let self, self.sheetID == id else { return }
                self.sheet = nil
                self.sheetID = nil
            }
        }
        let session: ASWebAuthenticationSession
        if #available(iOS 17.4, *) {
            session = ASWebAuthenticationSession(url: page, callback: ASWebAuthenticationSession.Callback.customScheme(Self.sheetCallbackScheme), completionHandler: onEnd)
        } else {
            session = ASWebAuthenticationSession(url: page, callbackURLScheme: Self.sheetCallbackScheme, completionHandler: onEnd)
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        #if PUBLIK_TEST_HOOKS
        // CI only: a sheet with no shared sign-in asks no "wants to use … to sign in" question, so it runs unattended.
        if Publik.hook("PUBLIK_SHEET_EPHEMERAL") == "1" { session.prefersEphemeralWebBrowserSession = true }
        #endif
        sheet = session
        sheetID = id
        let started = session.start()
        #if PUBLIK_TEST_HOOKS
        print("publik-sheet: \(started ? "opened" : "did not open") \(page.scheme ?? "")://\(page.host ?? "")\(page.port.map { ":\($0)" } ?? "")\(page.path)")
        // CI only: the person cancels the sheet after this many seconds.
        if started, let after = Double(Publik.hook("PUBLIK_SHEET_CANCEL_AFTER") ?? ""), after > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
                guard let self, self.sheetID == id else { return }
                print("publik-sheet: the test hook cancels the sheet")
                self.cancelSheet()
            }
        }
        #endif
        if !started, sheetID == id {
            sheet = nil
            sheetID = nil
        }
    }

    /// Closes the sign-in sheet, if one is open. The page in this view goes on (it has its own Cancel).
    func cancelSheet() {
        let open = sheet
        sheet = nil
        sheetID = nil
        open?.cancel()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let window = view.window { return window }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = action.request.url else { return decisionHandler(.cancel) }
        // "Continue with Google" or "Continue with GitHub": the page moves to publik-signin://oauth?url=…. The move never
        // happens. The sheet opens only for the page itself (the main frame) and only on publik's /signin-popup page.
        if PublikLinks.isSignInSheetRequest(target) {
            decisionHandler(.cancel)
            let page = action.targetFrame?.isMainFrame == true ? PublikLinks.signInSheetURL(from: target, origin: origin) : nil
            if let page { openSheet(page) }
            #if PUBLIK_TEST_HOOKS
            if page == nil { print("publik-sheet: refused a request (not publik's /signin-popup page, or not the page itself)") }
            #endif
            return
        }
        // targetFrame nil: a link that asks for a new window. It loads in this view when it is a publik page.
        guard let frame = action.targetFrame else {
            if PublikLinks.isPublikPage(target, origin: origin) { webView.load(action.request) }
            return decisionHandler(.cancel)
        }
        if frame.isMainFrame, PublikLinks.isEmbedDone(target, origin: origin) { reachedDone = true }
        decisionHandler(PublikLinks.signInMayLoad(target, mainFrame: frame.isMainFrame, origin: origin) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spinner.stopAnimating()
        // After the done page loaded: the device was linked before the page moved there.
        if reachedDone || webView.url.map({ PublikLinks.isEmbedDone($0, origin: origin) }) == true { finish("done") }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        let e = error as NSError
        // A load this view refused (a link that is not publik), or a load that a newer one replaced (for example the
        // move to /embed/done): nothing to show, the newer load goes on.
        if (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) || (e.domain == WKError.errorDomain && e.code == 102) { return }
        spinner.stopAnimating()
        if reachedDone { return finish("done") } // the done page did not load, but the device was linked before the move there
        PublikReport.message("Sign-in page: \(error.localizedDescription)")
        webView.isHidden = true
        problem.isHidden = false
        tryAgain.isHidden = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if !ended { load() }
    }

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
