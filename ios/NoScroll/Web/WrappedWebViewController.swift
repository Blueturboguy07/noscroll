import AVFoundation
import Foundation
import Network
import SafariServices
import SwiftUI
import UIKit
import WebKit

/// The wrapped browser.
///
/// Most of this file exists because of specific, documented failures in the app
/// we are cloning. Each one is annotated with the symptom it prevents — none of
/// this is defensive boilerplate.
final class WrappedWebViewController: UIViewController {

    private let session: WebSession
    private let startURL: URL
    private let engineSource: String
    private let bundleRaw: Data
    private let settings: [String: Bool]
    private let telemetry: Bool
    private let onBridge: (BridgeMessage) -> Void

    private var webView: WKWebView!
    private var restorationState: Data?

    // A page that does not arrive: see "A page that does not arrive".
    private var wanted: URL?
    private var pageIsOn = false
    private var isWhite = true
    private var failures = 0
    private var ends = 0
    private var lastEnd = Date.distantPast
    private var later: DispatchWorkItem?
    private var notLoaded: (UIView & UIContentView)?
    private let network = NWPathMonitor()
    private var offline = false

    init(session: WebSession,
         startURL: URL,
         dataStore: WKWebsiteDataStore,
         engineSource: String,
         bundleRaw: Data,
         settings: [String: Bool],
         telemetry: Bool,
         onBridge: @escaping (BridgeMessage) -> Void) {
        self.session = session
        self.startURL = startURL
        self.engineSource = engineSource
        self.bundleRaw = bundleRaw
        self.settings = settings
        self.telemetry = telemetry
        self.onBridge = onBridge
        super.init(nibName: nil, bundle: nil)
        configure(dataStore: dataStore)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    deinit { network.cancel() }

    // MARK: - Configuration

    private func configure(dataStore: WKWebsiteDataStore) {
        let controller = WKUserContentController()

        // The engine runs at documentStart so blocking CSS lands before first
        // paint. Injecting at documentEnd would let a Reel render and then
        // vanish, and that flicker is what makes a blocker feel broken.
        let config = engineConfigJSON()
        let bootstrap = """
        window.__NOSCROLL_CONFIG = \(config);
        \(engineSource)
        """
        controller.addUserScript(WKUserScript(source: bootstrap,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        controller.add(BridgeHandler(onBridge), name: "noscroll")

        let cfg = WKWebViewConfiguration()
        cfg.userContentController = controller
        cfg.websiteDataStore = dataStore

        // Without these, video plays fullscreen-only and is silent unless the
        // ringer is on.
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []

        // iPad: ask for the mobile page. By default an iPad web view asks for the desktop page, and
        // there YouTube shows a Shorts entry that the rules (written for m.youtube.com) do not hide.
        if UIDevice.current.userInterfaceIdiom == .pad {
            cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        }

        // Apple 2.5.6: WKWebView only. We use the stock mobile user agent
        // unmodified — a custom UA is a fingerprint that raises the rate of
        // "suspicious login attempt" checkpoints against our users' accounts.
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
    }

    private func engineConfigJSON() -> String {
        let bundleJSON = String(data: bundleRaw, encoding: .utf8) ?? "{}"
        let settingsJSON = (try? JSONSerialization.data(withJSONObject: settings))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        { "bundle": \(bundleJSON), "settings": \(settingsJSON), "telemetry": \(telemetry) }
        """
    }

    // MARK: - Lifecycle

    override func loadView() { view = webView }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureAudioSession()
        restoreOrLoad()

        NotificationCenter.default.addObserver(
            self, selector: #selector(keepPage),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(comeBack),
            name: UIApplication.willEnterForegroundNotification, object: nil)
        network.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let isBack = offline && path.status == .satisfied
            offline = path.status != .satisfied
            if isBack { tryAgain() }
        }
        network.start(queue: .main)
    }

    /// Video that plays silently unless the ringer is on is an audio-session
    /// problem, not a WebKit one.
    private func configureAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// iOS reaps the WebView process under memory pressure. Without restoration,
    /// switching to an authenticator app during 2FA and coming back produces a
    /// white screen and forces a restart — which blocks login entirely. That is
    /// the worst failure of a wrapped web app, because the user cannot get past it.
    ///
    /// A tap on the service is not that case: it opens the home page of the service. A page that was kept from
    /// an earlier visit came back on every tap, as the first page a person had ever opened.
    private func restoreOrLoad() {
        watch()
        if let state = restorationState ?? takeKeptPage() {
            webView.interactionState = state
            return
        }
        webView.load(URLRequest(url: homeURL()))
    }

    private static let statePrefix = "noscroll.state."
    private var stateKey: String { Self.statePrefix + session.id.uuidString }

    /// The page for the case that the web process ends while this screen is open.
    private func saveState() {
        if webView.backForwardList.currentItem != nil, let state = webView.interactionState as? Data {
            restorationState = state
        }
    }

    /// iOS can end the whole app while it is in the background, for example while a person reads the sign-in code
    /// in the mail app. Only for that case the page is on the disk: it is written when the app goes to the
    /// background with this page on screen, and it goes away when the app comes back.
    @objc private func keepPage() {
        saveState()
        guard viewIfLoaded?.window != nil, let state = restorationState else { return }
        UserDefaults.standard.set(["page": state, "at": Date()], forKey: stateKey)
    }

    private func dropKeptPage() { UserDefaults.standard.removeObject(forKey: stateKey) }

    @objc private func comeBack() {
        dropKeptPage()
        ends = 0 // iOS ends pages while the app is in the background: that is no fault of the page
        tryAgain()
    }

    /// The page that was open when iOS ended the app, one time, and not later than ten minutes after that.
    private func takeKeptPage() -> Data? {
        let kept = Self.keptPage(stateKey)
        dropKeptPage()
        return kept
    }

    private static func keptPage(_ key: String) -> Data? {
        let kept = UserDefaults.standard.dictionary(forKey: key)
        guard let at = kept?["at"] as? Date, (0..<600).contains(Date().timeIntervalSince(at)) else { return nil }
        return kept?["page"] as? Data
    }

    /// At the start of the app: a page of a service that nobody opened again does not stay on the disk.
    static func dropOldPages() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys
        where key.hasPrefix(statePrefix) && keptPage(key) == nil {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - A page that does not arrive

    // WebKit draws nothing when a page does not load, so the screen stayed white for ever. A page that fails is asked
    // for again after 1 s and after 4 s. Then a short page says so, until a page arrives. While a complete page is on
    // the screen, a link that fails changes nothing.

    /// A connection can open and stay silent: no page and no error comes. After 15 s the page is asked for again.
    /// The second time the load goes on behind the message, because a slow connection can still bring the page.
    private func watch() {
        after(15) { me in
            guard me.failures == 0 else { return me.showNotLoaded(trying: false) }
            me.failures = 1
            me.loadAgain()
        }
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping (WrappedWebViewController) -> Void) {
        later?.cancel()
        let item = DispatchWorkItem { [weak self] in self.map(work) }
        later = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func loadAgain() {
        webView.stopLoading()
        webView.load(URLRequest(url: wanted ?? homeURL()))
        watch()
    }

    private func pageFailed() {
        guard !pageIsOn else { return }
        let waits: [TimeInterval] = [1, 4]
        if failures < waits.count {
            after(waits[failures]) { $0.loadAgain() }
            failures += 1
        } else {
            later?.cancel()
            showNotLoaded(trying: false)
        }
    }

    private func pageFailed(_ error: Error) {
        switch ((error as NSError).domain, (error as NSError).code) {
        case (NSURLErrorDomain, NSURLErrorCancelled): break // another load took its place
        case ("WebKitErrorDomain", 102): // decidePolicyFor stopped it: a link that opens elsewhere
            later?.cancel()
            // The first page of the service went elsewhere: nothing is behind the Safari sheet.
            if isWhite || notLoaded != nil { showNotLoaded(trying: false) }
        default: pageFailed()
        }
    }

    /// "Try Again", the network is back, or the app comes to the front: only while the message is on the screen.
    @objc private func tryAgain() {
        guard notLoaded != nil else { return }
        failures = 0
        showNotLoaded(trying: true)
        loadAgain()
    }

    private func showNotLoaded(trying: Bool) {
        let content = UIHostingConfiguration {
            PageNotLoaded(trying: trying) { [weak self] in self?.tryAgain() }
        }
        .margins(.all, 0)
        if let notLoaded {
            notLoaded.configuration = content
            return
        }
        let page = content.makeContentView()
        page.backgroundColor = UIColor(Theme.paper) // .background of the configuration draws only in a cell
        page.frame = view.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        page.accessibilityViewIsModal = true
        view.addSubview(page)
        notLoaded = page
        UIAccessibility.post(notification: .screenChanged, argument: page) // VoiceOver reads it
    }

    /// Supplied by the caller from the service definition. It used to be a
    /// switch over two hardcoded cases with `default: instagram`, which sent
    /// all six other services to Instagram.
    private func homeURL() -> URL { startURL }

    /// The service's own domains, from the `match` patterns of its rule bundle (ServiceLinks, NoScrollCore).
    private lazy var serviceDomains: [String] = {
        let match = (try? JSONDecoder().decode(RuleBundle.self, from: bundleRaw))?.services[session.service]?.match ?? []
        let domains = ServiceLinks.domains(fromMatch: match)
        return domains.isEmpty ? [startURL.host?.lowercased() ?? ""].filter { !$0.isEmpty } : domains
    }()

    /// A link that leaves the service: the in-app Safari sheet shows it. The web view never shows another site.
    private func openOutside(_ url: URL) {
        guard presentedViewController == nil else { return }
        let safari = SFSafariViewController(url: url)
        safari.dismissButtonStyle = .close
        present(safari, animated: true)
    }
}

// MARK: - Navigation

extension WrappedWebViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow); return
        }

        // Cancel app-scheme navigations. Instagram's web pages try hard to hand
        // off to the native app; since we have that app shielded, following the
        // link would eject the user into a shield screen mid-flow and look like
        // the wrapper crashed.
        if let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "data", "blob"].contains(scheme) {
            decisionHandler(.cancel); return
        }

        // A page of another site (a link in a post, a profile's web site, a redirect of a link shim) opens in
        // the in-app Safari sheet, not here: the web view shows only the service and its sign-in pages, so the
        // app gives no unrestricted web access. Frames inside a page of the service are not checked.
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if mainFrame, !ServiceLinks.staysInApp(url, serviceDomains: serviceDomains) {
            decisionHandler(.cancel)
            openOutside(url)
            return
        }

        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        wanted = webView.url ?? wanted
        if !pageIsOn { watch() }
    }

    /// The first part of the page is here.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        later?.cancel()
        pageIsOn = false
        isWhite = false
        notLoaded?.removeFromSuperview()
        notLoaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageIsOn = true
        failures = 0
        saveState()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }

    /// A crashed WebView must recover, not sit blank.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // In these sites most pages open without a load, so the state of the last load is an older page.
        saveState()
        pageIsOn = false
        isWhite = true
        // It ended again before the page was there: not at once again, and not for ever.
        guard failures == 0 else { return pageFailed() }
        failures = 1
        // A page can end its process each time, soon after it is there. The third time in a row the home page of the
        // service comes in its place, and after that the message: not for ever either.
        ends = Date().timeIntervalSince(lastEnd) < 60 ? ends + 1 : 1
        lastEnd = Date()
        if ends > 3 { return showNotLoaded(trying: false) }
        if ends == 3 { restorationState = nil; dropKeptPage() }
        restoreOrLoad()
    }
}

/// In the place of a page that did not load.
private struct PageNotLoaded: View {
    let trying: Bool
    let tryAgain: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Text("This page did not load. Check your internet.")
                .font(Theme.body(19, .semibold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            PrimaryButton(title: "Try Again", busy: trying, action: tryAgain)
        }
        .padding(28)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - UI delegate

/// WKUIDelegate is MANDATORY, not optional. Without these callbacks, `<input
/// type=file>` pickers and getUserMedia fail *silently*, and "upload a video to
/// a post or story" stops working. The feature looks broken rather than
/// unsupported.
extension WrappedWebViewController: WKUIDelegate {

    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Prompt the user via the system permission sheet rather than silently
        // denying. Requires NSCameraUsageDescription / NSMicrophoneUsageDescription.
        decisionHandler(.prompt)
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target=_blank inside a wrapper should navigate in place, not vanish.
        if let url = navigationAction.request.url, navigationAction.targetFrame == nil {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

// MARK: - Bridge

enum BridgeMessage {
    case probe(ruleId: String, expected: Int, actual: Int, bundleVersion: Int)
    case blocked(ruleId: String, count: Int)
    case route(path: String, blocked: Bool)
    case authSurface(active: Bool)
    case breakage(ruleId: String, detail: String)
    case ready(bundleVersion: Int, service: String)
}

private final class BridgeHandler: NSObject, WKScriptMessageHandler {
    private let onMessage: (BridgeMessage) -> Void
    init(_ onMessage: @escaping (BridgeMessage) -> Void) { self.onMessage = onMessage }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }

        switch type {
        case "probe":
            onMessage(.probe(ruleId: dict["ruleId"] as? String ?? "",
                             expected: dict["expected"] as? Int ?? 0,
                             actual: dict["actual"] as? Int ?? 0,
                             bundleVersion: dict["bundleVersion"] as? Int ?? 0))
        case "blocked":
            onMessage(.blocked(ruleId: dict["ruleId"] as? String ?? "",
                               count: dict["count"] as? Int ?? 0))
        case "route":
            onMessage(.route(path: dict["path"] as? String ?? "",
                             blocked: dict["blocked"] as? Bool ?? false))
        case "auth-surface":
            onMessage(.authSurface(active: dict["active"] as? Bool ?? false))
        case "breakage":
            onMessage(.breakage(ruleId: dict["ruleId"] as? String ?? "",
                                detail: dict["detail"] as? String ?? ""))
        case "ready":
            onMessage(.ready(bundleVersion: dict["bundleVersion"] as? Int ?? 0,
                             service: dict["service"] as? String ?? ""))
        default:
            break
        }
    }
}
