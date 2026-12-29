package app.noscroll

import android.content.SharedPreferences
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy

/** The step "Found a bug? Have an idea?" shows one time for each install. */
class FeedbackStepTest {
    /** The settings of the phone: they stay when the app starts again. `writes = false`: a full or broken disk. */
    private fun settings(writes: Boolean = true): SharedPreferences {
        val saved = mutableMapOf<String, Any?>()
        lateinit var editor: SharedPreferences.Editor
        editor = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences.Editor::class.java)) { _, call, args ->
            if (call.name.startsWith("put")) { if (writes) saved[args[0] as String] = args[1]; editor } else null
        } as SharedPreferences.Editor
        return Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, call, args ->
            if (call.name == "edit") editor else saved[args[0] as String] ?: args[1]
        } as SharedPreferences
    }
    private fun startAgain() { PublikReport.stepClosed = false }
    @After fun reset() = startAgain()

    @Test fun itShowsUntilThePersonClosesIt() {
        val phone = settings()
        assertTrue("a new install, or an update", PublikReport.stepDue(phone))
        startAgain()
        assertTrue("not closed yet", PublikReport.stepDue(phone))
        PublikReport.stepSeen(phone)
        assertFalse("closed", PublikReport.stepDue(phone))
        startAgain()
        assertFalse("the next start", PublikReport.stepDue(phone))
    }

    @Test fun withNoSettingsItShowsOneTimeForEachStart() {
        val phone = settings(writes = false)
        PublikReport.stepSeen(phone)
        assertFalse(PublikReport.stepDue(phone))
        startAgain()
        assertTrue(PublikReport.stepDue(phone))
    }
}
