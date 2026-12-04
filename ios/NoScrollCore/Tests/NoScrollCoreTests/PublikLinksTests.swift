import XCTest
@testable import NoScrollCore

/// Sign in with publik runs inside the app (publik's /embed/claim/<code> page in the app's web view).
/// Settings opens only publik's bare in-app pages.
final class PublikLinksTests: XCTestCase {
    private let publik = "https://publikhq.com"

    func testEmbedURLFromPublikComesFirst() {
        XCTAssertEqual(PublikLinks.embedClaimURL(embedURL: "https://publikhq.com/embed/claim/ABCD-2345",
                                                 claimURL: "https://publikhq.com/claim/WXYZ-6789", origin: publik)?.absoluteString,
                       "https://publikhq.com/embed/claim/ABCD-2345")
    }

    func testEmbedURLIsDerivedFromTheClaimURL() {
        XCTAssertEqual(PublikLinks.embedClaimURL(embedURL: nil, claimURL: "https://publikhq.com/claim/ABCD-2345", origin: publik)?.absoluteString,
                       "https://publikhq.com/embed/claim/ABCD-2345")
        // An embed_url that is not publik's sign-in page falls back to the claim_url.
        XCTAssertEqual(PublikLinks.embedClaimURL(embedURL: "https://evil.example/embed/claim/ABCD-2345",
                                                 claimURL: "https://publikhq.com/claim/ABCD-2345", origin: publik)?.absoluteString,
                       "https://publikhq.com/embed/claim/ABCD-2345")
    }

    func testEmbedURLWithATestOrigin() {
        XCTAssertEqual(PublikLinks.embedClaimURL(embedURL: nil, claimURL: "http://127.0.0.1:8787/claim/ABCD-2345",
                                                 origin: "http://127.0.0.1:8787")?.absoluteString,
                       "http://127.0.0.1:8787/embed/claim/ABCD-2345")
    }

    func testEmbedURLRefusesEveryOtherPage() {
        let refused: [(String?, String?)] = [
            (nil, nil),
            ("", ""),
            ("https://publikhq.com/claim/ABCD-2345", nil),          // the site's claim page, not the embedded one
            ("https://publikhq.com/embed/claim/", nil),             // no code
            ("https://publikhq.com/embed/claim/../wallet", nil),    // out of /embed/claim/
            ("http://publikhq.com/embed/claim/ABCD-2345", nil),     // not https
            ("https://publikhq.com:8443/embed/claim/ABCD-2345", nil),
            ("https://publikhq.com.evil.example/embed/claim/ABCD-2345", nil),
            ("https://publikhq.com@evil.example/embed/claim/ABCD-2345", nil),
            ("https://user@publikhq.com/embed/claim/ABCD-2345", nil),
            ("https://publikhq.com/embed/claim/AB CD", nil),
            ("javascript:alert(1)", "noscroll://claim/ABCD-2345"),
            (nil, "https://publikhq.com/wallet"),                   // a claim_url with no /claim/
            (nil, "https://evil.example/claim/ABCD-2345"),
        ]
        for (embed, claim) in refused {
            XCTAssertNil(PublikLinks.embedClaimURL(embedURL: embed, claimURL: claim, origin: publik), "\(embed ?? "nil") / \(claim ?? "nil")")
        }
    }

    func testTheSignInEndsAtEmbedDone() {
        XCTAssertTrue(PublikLinks.isEmbedDone(URL(string: "https://publikhq.com/embed/done")!, origin: publik))
        XCTAssertTrue(PublikLinks.isEmbedDone(URL(string: "https://publikhq.com/embed/done?app=publik%20NoScroll")!, origin: publik))
        XCTAssertFalse(PublikLinks.isEmbedDone(URL(string: "https://publikhq.com/embed/claim/ABCD-2345")!, origin: publik))
        XCTAssertFalse(PublikLinks.isEmbedDone(URL(string: "https://evil.example/embed/done")!, origin: publik))
        XCTAssertFalse(PublikLinks.isEmbedDone(URL(string: "http://publikhq.com/embed/done")!, origin: publik))
    }

    func testTheSignInViewLoadsOnlyPublikPages() {
        func may(_ s: String, main: Bool = true) -> Bool { PublikLinks.signInMayLoad(URL(string: s)!, mainFrame: main, origin: publik) }
        XCTAssertTrue(may("https://publikhq.com/embed/claim/ABCD-2345"))
        XCTAssertTrue(may("https://publikhq.com/embed/done?app=x"))
        XCTAssertFalse(may("https://accounts.google.com/o/oauth2/auth"))
        XCTAssertFalse(may("https://example.com/"))
        XCTAssertFalse(may("http://publikhq.com/embed/claim/ABCD-2345"))
        XCTAssertFalse(may("mailto:help@publikhq.com"))
        XCTAssertFalse(may("tel:123"))
        XCTAssertFalse(may("itms-apps://apps.apple.com/app/id1"))
        XCTAssertFalse(may("about:blank"))
        // A frame inside publik's page (for example a check that the person is not a bot) may load https.
        XCTAssertTrue(may("https://challenges.cloudflare.com/x", main: false))
        XCTAssertTrue(may("about:blank", main: false))
        XCTAssertFalse(may("http://example.com/", main: false))
        XCTAssertFalse(may("noscroll://x", main: false))
    }

    // MARK: Google and GitHub in the system sign-in sheet (0.1.8)

    func testTheEmbedPageAsksForTheSignInSheet() {
        XCTAssertEqual(PublikLinks.signInSheetCallback(scheme: "noscroll"), "noscroll://publik-signin-done")
        let page = PublikLinks.embedClaimURLWithSignInSheet(URL(string: "https://publikhq.com/embed/claim/ABCD-2345")!, callbackScheme: "noscroll")
        XCTAssertEqual(page.absoluteString, "https://publikhq.com/embed/claim/ABCD-2345?signin=sheet&cb=noscroll://publik-signin-done")
        let query = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first(where: { $0.name == "signin" })?.value, "sheet")
        XCTAssertEqual(query.first(where: { $0.name == "cb" })?.value, "noscroll://publik-signin-done")
        // The cb address has the form that publik accepts (lib/embed/paths.ts SHEET_CALLBACK_RE).
        let cb = query.first(where: { $0.name == "cb" })?.value ?? ""
        XCTAssertNotNil(cb.range(of: "^[a-z][a-z0-9+.-]{1,40}://publik-signin-done$", options: .regularExpression))
        // The page is still publik's embedded sign-in page, so the view may start on it.
        XCTAssertTrue(PublikLinks.signInMayLoad(page, mainFrame: true, origin: publik))
        XCTAssertFalse(PublikLinks.isEmbedDone(page, origin: publik))
    }

    func testTheSheetQueryKeepsTheOtherItemsAndReplacesAnOldOne() {
        let page = PublikLinks.embedClaimURLWithSignInSheet(URL(string: "https://publikhq.com/embed/claim/ABCD-2345?ref=app&signin=popup&cb=x")!,
                                                            callbackScheme: "noscroll")
        let query = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.map(\.name), ["ref", "signin", "cb"])
        XCTAssertEqual(query.map { $0.value ?? "" }, ["app", "sheet", "noscroll://publik-signin-done"])
        XCTAssertEqual(page.path, "/embed/claim/ABCD-2345")
    }

    /// publik's request, as the page makes it: publik-signin://oauth?url=encodeURIComponent(<origin>/signin-popup?…&cb=…).
    private func request(_ address: String) -> URL {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()") // encodeURIComponent keeps these
        return URL(string: "publik-signin://oauth?url=" + address.addingPercentEncoding(withAllowedCharacters: allowed)!)!
    }

    func testTheSheetOpensOnlyPublikSignInWindow() {
        let popup = "https://publikhq.com/signin-popup?provider=google&code=ABCD-2345&n=" + String(repeating: "ab", count: 32)
            + "&cb=noscroll%3A%2F%2Fpublik-signin-done"
        let req = request(popup)
        XCTAssertTrue(PublikLinks.isSignInSheetRequest(req))
        XCTAssertEqual(PublikLinks.signInSheetURL(from: req, origin: publik)?.absoluteString, popup)
        XCTAssertEqual(PublikLinks.signInSheetURL(from: req, origin: publik)?.host, "publikhq.com")
        // GitHub too.
        XCTAssertNotNil(PublikLinks.signInSheetURL(from: request(popup.replacingOccurrences(of: "google", with: "github")), origin: publik))
        // The request itself is never a page the view loads.
        XCTAssertFalse(PublikLinks.signInMayLoad(req, mainFrame: true, origin: publik))
        XCTAssertFalse(PublikLinks.signInMayLoad(req, mainFrame: false, origin: publik))
    }

    func testTheSheetRefusesEveryOtherAddress() {
        let refused = [
            "https://evil.example/signin-popup?provider=google",           // another site
            "https://publikhq.com.evil.example/signin-popup?provider=google",
            "https://publikhq.com@evil.example/signin-popup?provider=google",
            "https://user@publikhq.com/signin-popup?provider=google",
            "http://publikhq.com/signin-popup?provider=google",            // not https
            "https://publikhq.com:8443/signin-popup?provider=google",
            "https://publikhq.com/signin-popup",                           // no query: not the window the page opens
            "https://publikhq.com/signin-popup/../wallet?x=1",
            "https://publikhq.com/signin-popupx?provider=google",
            "https://publikhq.com/wallet?next=/signin-popup?provider=google",
            "https://publikhq.com/embed/claim/ABCD-2345",
            "https://accounts.google.com/o/oauth2/auth?client_id=x",
            "javascript:alert(1)",
            "noscroll://publik-signin-done",
            "https://publikhq.com/signin-popup?provider=google x",
            "",
        ]
        for address in refused {
            XCTAssertNil(PublikLinks.signInSheetURL(from: request(address), origin: publik), address)
        }
        let good = "https://publikhq.com/signin-popup?provider=google&n=1"
        // Not a publik-signin://oauth request, or two url items, or none.
        XCTAssertNil(PublikLinks.signInSheetURL(from: URL(string: "publik-signin://other?url=" + good)!, origin: publik))
        XCTAssertNil(PublikLinks.signInSheetURL(from: URL(string: "https://publikhq.com/oauth?url=" + good)!, origin: publik))
        XCTAssertNil(PublikLinks.signInSheetURL(from: URL(string: "publik-signin://oauth?url=\(good)&url=https://evil.example/")!, origin: publik))
        XCTAssertNil(PublikLinks.signInSheetURL(from: URL(string: "publik-signin://oauth")!, origin: publik))
        XCTAssertFalse(PublikLinks.isSignInSheetRequest(URL(string: "https://publikhq.com/signin-popup?x=1")!))
    }

    func testTheSheetWithATestOrigin() {
        let origin = "http://127.0.0.1:8787"
        let popup = "\(origin)/signin-popup?provider=google&code=ABCD-2345&n=1"
        XCTAssertEqual(PublikLinks.signInSheetURL(from: request(popup), origin: origin)?.absoluteString, popup)
        // The App Store build's origin never opens a test address, and the reverse.
        XCTAssertNil(PublikLinks.signInSheetURL(from: request(popup), origin: publik))
        XCTAssertNil(PublikLinks.signInSheetURL(from: request("https://publikhq.com/signin-popup?provider=google"), origin: origin))
        XCTAssertNil(PublikLinks.signInSheetURL(from: request("http://127.0.0.1:9999/signin-popup?provider=google"), origin: origin))
    }

    func testDeleteAccountURLIsTheInAppPage() {
        XCTAssertEqual(PublikLinks.deleteAccountURL(origin: "https://publikhq.com")?.absoluteString,
                       "https://publikhq.com/in-app/delete-account")
    }

    func testPrivacyURLIsTheInAppPage() {
        XCTAssertEqual(PublikLinks.privacyURL(origin: "https://publikhq.com")?.absoluteString,
                       "https://publikhq.com/in-app/privacy")
    }

    func testSupportURLIsTheInAppPage() {
        XCTAssertEqual(PublikLinks.supportURL(origin: "https://publikhq.com")?.absoluteString,
                       "https://publikhq.com/in-app/support")
    }
}
