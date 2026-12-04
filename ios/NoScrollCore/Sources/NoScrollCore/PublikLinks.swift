import Foundation

/// The publik pages that the app shows.
/// - Sign in with publik runs INSIDE the app: publik's /embed/claim/<code> page in the app's own web view
///   (PublikSignInController). No browser opens. Only "Continue with Google" and "Continue with GitHub" open
///   publik's /signin-popup page in the system sign-in sheet, because those two refuse a web view.
/// - Settings opens publik's bare "in-app" pages (no site navigation, no footer, no prices and no plan
///   links) in its in-app browser.
public enum PublikLinks {

    /// Sign in with publik inside the app: publik's /embed/claim/<code> page. publik's `embed_url` comes
    /// first; else its `claim_url` with the first "/claim/" made "/embed/claim/". nil when neither gives a
    /// page under <origin>/embed/claim/ (same scheme, host and port as publik), so the web view never
    /// starts on any other page.
    public static func embedClaimURL(embedURL: String?, claimURL: String?, origin: String) -> URL? {
        if let url = embedPage(embedURL, origin: origin) { return url }
        guard let claim = claimURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              let r = claim.range(of: "/claim/") else { return nil }
        return embedPage(claim.replacingCharacters(in: r, with: "/embed/claim/"), origin: origin)
    }

    private static let embedClaimPrefix = "/embed/claim/"

    private static func embedPage(_ value: String?, origin: String) -> URL? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.contains(where: { $0.isWhitespace || $0 == "\\" }),
              let url = URL(string: text), isPublikPage(url, origin: origin),
              url.path.hasPrefix(embedClaimPrefix), url.path.count > embedClaimPrefix.count,
              !url.pathComponents.contains("..")
        else { return nil }
        return url
    }

    /// True when `url` is a page of publik itself: the same scheme, host and port as `origin`.
    /// In the App Store build `origin` is https://publikhq.com, so only https publik pages pass.
    public static func isPublikPage(_ url: URL, origin: String) -> Bool {
        guard let o = URLComponents(string: origin), let u = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http",
              scheme == o.scheme?.lowercased(),
              let host = u.host?.lowercased(), !host.isEmpty, host == o.host?.lowercased(),
              u.user == nil, u.password == nil
        else { return false }
        let standard = scheme == "https" ? 443 : 80
        return (u.port ?? standard) == (o.port ?? standard)
    }

    /// The last page of the sign-in: a publik page whose path starts with /embed/done. The web view closes there.
    public static func isEmbedDone(_ url: URL, origin: String) -> Bool {
        isPublikPage(url, origin: origin) && url.path.hasPrefix("/embed/done")
    }

    /// What the sign-in web view may load. The page itself (the main frame): publik only. A frame inside the
    /// page: https, about:blank, about:srcdoc, or publik. Everything else is refused, and a refused link goes
    /// nowhere: the web view never hands a link to another app or to a browser.
    public static func signInMayLoad(_ url: URL, mainFrame: Bool, origin: String) -> Bool {
        if isPublikPage(url, origin: origin) { return true }
        if mainFrame { return false }
        let text = url.absoluteString.lowercased()
        return url.scheme?.lowercased() == "https" || text == "about:blank" || text == "about:srcdoc"
    }

    // MARK: Google and GitHub in the system sign-in sheet (0.1.8)
    //
    // Google and GitHub refuse to sign in inside an app's web view. With `?signin=sheet&cb=<scheme>://publik-signin-done`
    // on the embedded page, publik shows "Continue with Google" and "Continue with GitHub". A press moves the page to
    // `publik-signin://oauth?url=<publik's /signin-popup page>`. The sign-in view cancels that move and opens the page
    // in the system sign-in sheet (ASWebAuthenticationSession). There the person signs in and presses Continue; the
    // page then moves to the cb address, which ends the sheet. The embedded page asks publik for the result by itself
    // and moves to /embed/done as before.

    /// The address that ends the system sign-in sheet: the app's own URL scheme, never a web address.
    public static func signInSheetCallback(scheme: String) -> String {
        "\(scheme.lowercased())://publik-signin-done"
    }

    /// The embedded sign-in page with `signin=sheet` and `cb=<scheme>://publik-signin-done`, so that publik shows
    /// the Google and GitHub buttons. The other query items of the page stay; an old `signin` or `cb` is replaced.
    public static func embedClaimURLWithSignInSheet(_ url: URL, callbackScheme: String) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (parts.queryItems ?? []).filter { $0.name != "signin" && $0.name != "cb" }
        items.append(URLQueryItem(name: "signin", value: "sheet"))
        items.append(URLQueryItem(name: "cb", value: signInSheetCallback(scheme: callbackScheme)))
        parts.queryItems = items
        return parts.url ?? url
    }

    /// The page asks for the system sign-in sheet: a move to `publik-signin:…`. The sign-in view cancels every
    /// such move, also one that `signInSheetURL` refuses.
    public static func isSignInSheetRequest(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "publik-signin"
    }

    /// The page to open in the system sign-in sheet, from the page's request `publik-signin://oauth?url=<address>`.
    /// Only publik's own sign-in window passes: the address must start with `<origin>/signin-popup?` (in the App
    /// Store build `https://publikhq.com/signin-popup?`), with the same scheme, host and port as publik, the path
    /// /signin-popup and no user name or password. nil for anything else: then no sheet opens.
    public static func signInSheetURL(from request: URL, origin: String) -> URL? {
        guard isSignInSheetRequest(request), request.host?.lowercased() == "oauth",
              let items = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let values = items.filter { $0.name == "url" }.compactMap(\.value)
        guard values.count == 1, let text = values.first,
              text.hasPrefix("\(origin)/signin-popup?"),
              !text.contains(where: { $0.isWhitespace || $0 == "\\" }),
              let url = URL(string: text), isPublikPage(url, origin: origin), url.path == "/signin-popup"
        else { return nil }
        return url
    }

    /// Delete account: publik's bare in-app delete page.
    public static func deleteAccountURL(origin: String) -> URL? {
        URL(string: "\(origin)/in-app/delete-account")
    }

    /// Privacy policy: publik's bare in-app privacy page.
    public static func privacyURL(origin: String) -> URL? {
        URL(string: "\(origin)/in-app/privacy")
    }

    /// Help and support: publik's bare in-app support page.
    public static func supportURL(origin: String) -> URL? {
        URL(string: "\(origin)/in-app/support")
    }
}
