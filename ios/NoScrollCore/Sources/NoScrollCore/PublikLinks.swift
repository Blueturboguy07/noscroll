import Foundation

/// The publik pages that the app shows.
/// - Sign in with publik runs INSIDE the app: publik's /embed/claim/<code> page in the app's own web view
///   (PublikSignInController). No browser and no browser sheet opens.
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
