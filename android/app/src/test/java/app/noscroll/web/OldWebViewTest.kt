package app.noscroll.web

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OldWebViewTest {
    @Test
    fun aWebViewThatCannotHideReelsIsTooOld() {
        assertTrue(OldWebView.isTooOld("83.0.4103.106")) // the emulator of Android 11
        assertTrue(OldWebView.isTooOld("104.0.5112.97"))
        assertFalse(OldWebView.isTooOld("105.0.5195.136"))
        assertFalse(OldWebView.isTooOld("143.0.7499.52"))
    }

    /** No false alarm when a phone gives no number. */
    @Test
    fun anUnknownVersionIsNotTooOld() {
        assertFalse(OldWebView.isTooOld(null))
        assertFalse(OldWebView.isTooOld("dev"))
    }
}
