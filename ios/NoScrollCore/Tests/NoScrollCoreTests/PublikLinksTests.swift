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
