package app.noscroll

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.net.CookieHandler
import java.net.CookieManager
import java.net.HttpCookie
import java.net.ServerSocket
import java.net.URI
import java.net.URL
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** The rules of an update that need no phone. No test calls the real server. */
class PublikUpdateTest {
    private val sha = "ab".repeat(32)
    private val hosts = setOf("publikhq.com", "github.com")

    @After fun reset() = CookieHandler.setDefault(null)

    private fun list(vararg change: Pair<String, String>): String {
        val all = mutableMapOf("version" to "\"0.1.12\"", "versionCode" to "12", "url" to "\"https://github.com/a.apk\"", "sha256" to "\"$sha\"", "size" to "123", "notes" to "\"One line\"", "minSdk" to "26")
        all.putAll(change)
        return all.entries.joinToString(",", "{", "}") { "\"${it.key}\":${it.value}" }
    }

    @Test fun `numbers are compared, not letters`() {
        assertTrue(PublikUpdate.newer("0.1.10", "0.1.9"))
        assertTrue(PublikUpdate.newer("1", "0.9.9"))
        assertTrue(PublikUpdate.newer("0.1.11.1", "0.1.11"))
        assertTrue(PublikUpdate.newer("0.1.12", "v0.1.11-debug3"))
        assertFalse(PublikUpdate.newer("0.1.9", "0.1.10"))
        assertFalse(PublikUpdate.newer("0.1.11", "0.1.11"))
        assertFalse(PublikUpdate.newer("0.1.11", "0.1.11-beta2"))
        assertFalse(PublikUpdate.newer("1.0", "1.0.0"))
    }

    @Test fun `only https and only the named hosts`() {
        fun ok(url: String, test: String? = null) = PublikUpdate.allowed(URL(url), hosts, test)
        assertTrue(ok("https://github.com/x.apk"))
        assertTrue(ok("https://GitHub.com:443/x.apk"))
        for (bad in listOf("http://github.com/x.apk", "https://github.com:8443/x.apk", "https://github.com.evil.com/x.apk", "https://evilgithub.com/x.apk",
            "https://me@github.com/x.apk", "https://github.com@evil.com/x.apk", "https://raw.githubusercontent.com/x.apk", "ftp://github.com/x.apk")) assertFalse(bad, ok(bad))
        assertFalse(ok("http://10.0.2.2:8787/x.apk"))
        assertTrue(ok("http://10.0.2.2:8787/x.apk", "http://10.0.2.2:8787"))
        assertFalse(ok("http://10.0.2.2:8788/x.apk", "http://10.0.2.2:8787"))
        assertFalse(ok("http://10.0.2.2:87870/x.apk", "http://10.0.2.2:8787"))
    }

    @Test fun `a list with a wrong value is no list`() {
        val good = PublikUpdate.Offer.read(list())!!
        assertEquals(listOf("0.1.12", 12L, 123L, "One line", 26), listOf(good.version, good.code, good.size, good.notes, good.minSdk))
        val open = PublikUpdate.Offer.read(list("versionCode" to "null", "minSdk" to "null", "notes" to "null", "sha256" to "\"${sha.uppercase()}\""))!!
        assertEquals(listOf(0L, 0, "", sha), listOf(open.code, open.minSdk, open.notes, open.sha256))
        assertEquals(200, PublikUpdate.Offer.read(list("notes" to "\"${"a".repeat(900)}\""))!!.notes.length)
        assertNotNull(PublikUpdate.Offer.read(list("size" to "${200L * 1024 * 1024}")))
        for (bad in listOf("size" to "${200L * 1024 * 1024 + 1}", "size" to "0", "sha256" to "\"abc\"", "sha256" to "null", "version" to "\"../1\"", "version" to "null", "url" to "\"\""))
            assertNull("$bad", PublikUpdate.Offer.read(list(bad)))
        assertNull(PublikUpdate.Offer.read("<html>"))
        assertNull(PublikUpdate.Offer.read(null))
    }

    @Test fun `a copy gives the sha256 and stops at the size`() {
        val out = ByteArrayOutputStream()
        val told = mutableListOf<Int>()
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", PublikUpdate.copy(ByteArrayInputStream("abc".toByteArray()), out, 3) { told += it })
        assertEquals("abc", out.toString())
        assertEquals(listOf(100), told)
        try { PublikUpdate.copy(ByteArrayInputStream("abcd".toByteArray()), out, 3) {}; fail("it copied more") } catch (e: PublikUpdate.Refused) { }
    }

    @Test fun `the question has no cookie and no name of the phone`() {
        val cookies = CookieManager().apply { cookieStore.add(URI("http://127.0.0.1"), HttpCookie("session", "secret").apply { path = "/"; version = 0 }) }
        CookieHandler.setDefault(cookies)
        var head = ""
        val server = ServerSocket(0)
        val answer = thread {
            server.use { s -> s.accept().use { c ->
                while (!head.endsWith("\r\n\r\n")) head += c.getInputStream().read().toChar()
                c.getOutputStream().write("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:1/\r\nContent-Length: 0\r\n\r\n".toByteArray())
            } }
        }
        val c = PublikUpdate.connect(URL("http://127.0.0.1:${server.localPort}/api/updates/noscroll/android.json"))
        assertEquals(302, c.responseCode) // it does not follow a redirect by itself
        answer.join()
        assertFalse(head, head.contains("cookie", ignoreCase = true) || head.contains("secret"))
        assertTrue(head, head.contains("User-Agent: publik-update"))
        assertSame(cookies, CookieHandler.getDefault())
    }
}
