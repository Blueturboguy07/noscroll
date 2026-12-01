package app.noscroll.publik

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Sign in with publik runs inside the app (publik's /embed/claim/<code> page in the app's WebView).
 * The Status screen opens only publik's bare in-app pages.
 */
class PublikLinksTest {
    private val publik = "https://publikhq.com"

    @Test
    fun embedUrlFromPublikComesFirst() {
        assertEquals(
            "https://publikhq.com/embed/claim/ABCD-2345",
            Publik.embedClaimUrl("https://publikhq.com/embed/claim/ABCD-2345", "https://publikhq.com/claim/WXYZ-6789", publik),
        )
    }

    @Test
    fun embedUrlIsDerivedFromTheClaimUrl() {
        assertEquals("https://publikhq.com/embed/claim/ABCD-2345", Publik.embedClaimUrl(null, "https://publikhq.com/claim/ABCD-2345", publik))
        // An embed_url that is not publik's sign-in page falls back to the claim_url.
        assertEquals(
            "https://publikhq.com/embed/claim/ABCD-2345",
            Publik.embedClaimUrl("https://evil.example/embed/claim/ABCD-2345", "https://publikhq.com/claim/ABCD-2345", publik),
        )
    }

    @Test
    fun embedUrlWithATestOrigin() {
        assertEquals("http://10.0.2.2:8787/embed/claim/ABCD-2345", Publik.embedClaimUrl(null, "http://10.0.2.2:8787/claim/ABCD-2345", "http://10.0.2.2:8787"))
    }

    @Test
    fun embedUrlRefusesEveryOtherPage() {
        val refused = listOf(
            null to null,
            "" to "",
            "https://publikhq.com/claim/ABCD-2345" to null, // the site's claim page, not the embedded one
            "https://publikhq.com/embed/claim/" to null, // no code
            "https://publikhq.com/embed/claim/../wallet" to null, // out of /embed/claim/
            "http://publikhq.com/embed/claim/ABCD-2345" to null, // not https
            "https://publikhq.com:8443/embed/claim/ABCD-2345" to null,
            "https://publikhq.com.evil.example/embed/claim/ABCD-2345" to null,
            "https://publikhq.com@evil.example/embed/claim/ABCD-2345" to null,
            "https://user@publikhq.com/embed/claim/ABCD-2345" to null,
            "https://publikhq.com/embed/claim/AB CD" to null,
            "javascript:alert(1)" to "noscroll://claim/ABCD-2345",
            null to "https://publikhq.com/wallet", // a claim_url with no /claim/
            null to "https://evil.example/claim/ABCD-2345",
        )
        for ((embed, claim) in refused) assertNull("$embed / $claim", Publik.embedClaimUrl(embed, claim, publik))
    }

    @Test
    fun theSignInEndsAtEmbedDone() {
        assertTrue(Publik.isEmbedDone("https://publikhq.com/embed/done", publik))
        assertTrue(Publik.isEmbedDone("https://publikhq.com/embed/done?app=publik%20NoScroll", publik))
        assertFalse(Publik.isEmbedDone("https://publikhq.com/embed/claim/ABCD-2345", publik))
        assertFalse(Publik.isEmbedDone("https://evil.example/embed/done", publik))
        assertFalse(Publik.isEmbedDone("http://publikhq.com/embed/done", publik))
    }

    @Test
    fun theSignInViewLoadsOnlyPublikPages() {
        fun may(url: String, main: Boolean = true) = Publik.signInMayLoad(url, main, publik)
        assertTrue(may("https://publikhq.com/embed/claim/ABCD-2345"))
        assertTrue(may("https://publikhq.com/embed/done?app=x"))
        assertFalse(may("https://accounts.google.com/o/oauth2/auth"))
        assertFalse(may("https://example.com/"))
        assertFalse(may("http://publikhq.com/embed/claim/ABCD-2345"))
        assertFalse(may("mailto:help@publikhq.com"))
        assertFalse(may("intent://scan/#Intent;scheme=zxing;end"))
        assertFalse(may("market://details?id=x"))
        assertFalse(may("about:blank"))
        // A frame inside publik's page (for example a check that the person is not a bot) may load https.
        assertTrue(may("https://challenges.cloudflare.com/x", main = false))
        assertTrue(may("about:blank", main = false))
        assertFalse(may("http://example.com/", main = false))
        assertFalse(may("noscroll://x", main = false))
    }

    @Test
    fun deleteAccountUrlIsTheInAppPage() {
        assertEquals("https://publikhq.com/in-app/delete-account", Publik.deleteAccountUrl)
    }

    @Test
    fun privacyUrlIsTheInAppPage() {
        assertEquals("https://publikhq.com/in-app/privacy", Publik.privacyUrl)
    }
}
