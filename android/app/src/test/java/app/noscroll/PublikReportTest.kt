package app.noscroll

import app.noscroll.publik.Publik
import java.io.File
import java.net.ServerSocket
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Report a Bug: what goes to publik, against a server in this test. No test calls the real server. */
class PublikReportTest {
    private var head = ""
    private var body = ""

    @After fun reset() { PublikReport.origin = "https://publikhq.com" }

    private fun answer(status: String, json: String) {
        val server = ServerSocket(0)
        PublikReport.origin = "http://127.0.0.1:${server.localPort}"
        thread {
            server.use { s ->
                s.accept().use { c ->
                    val from = c.getInputStream()
                    head = ""
                    while (!head.endsWith("\r\n\r\n")) head += from.read().toChar()
                    val size = Regex("Content-Length: (\\d+)", RegexOption.IGNORE_CASE).find(head)!!.groupValues[1].toInt()
                    body = String(from.readNBytes(size), Charsets.UTF_8)
                    c.getOutputStream().write("HTTP/1.1 $status\r\nContent-Length: ${json.length}\r\nConnection: close\r\n\r\n$json".toByteArray())
                }
            }
        }
    }

    private fun send() = PublikReport.post("0.1.11", "The feed is back.\n\nNoScroll", "", listOf(byteArrayOf(1, 2, 3)), "pk_unit-test")

    @Test fun theReportGoesToPublik() {
        answer("200 OK", """{"ok":true,"statusPath":"/r/1"}""")
        assertNull(send())
        assertTrue(head.startsWith("POST /api/report "))
        assertTrue("Authorization: Bearer pk_unit-test" in head)
        for (part in listOf("name=\"appSlug\"\r\n\r\n${Publik.APP_SLUG}\r\n", "name=\"surface\"\r\n\r\nin_app\r\n", "name=\"platform\"\r\n\r\nandroid\r\n",
            "name=\"appVersion\"\r\n\r\n0.1.11\r\n", "The feed is back.", "filename=\"screenshot-1.jpg\"")) assertTrue(part, part in body)
        assertTrue("name=\"email\"" !in body)
    }

    @Test fun aFaultIsOneSentence() {
        answer("429 Too Many Requests", """{"ok":false,"error":"Too many reports. Try again in an hour."}""")
        assertEquals("Too many reports. Try again in an hour.", send())
        answer("502 Bad Gateway", "<html>")
        assertEquals("publik is not reachable. Check your connection.", send())
    }

    @Test fun keysAndMailAddressesGoOut() {
        assertEquals("Bearer [key] [key] [mail]", PublikReport.clean("Bearer abc.def pat_12 me@example.com"))
    }

    @Test fun ipAddressesGoOut() {
        assertEquals("connect [ip] refused, host:[ip].", PublikReport.clean("connect 192.168.1.20:8080 refused, host:10.0.0.1."))
        assertEquals("[ip], [ip]: [ip] [ip]", PublikReport.clean("[2001:db8::8a2e:370:7334]:443, fe80::1%wlan0: ::1 ::ffff:192.168.0.1"))
    }

    /** The menu of the app's icon finds its page only with the exact names. */
    @Test fun theIconMenuOpensThePage() {
        val shortcuts = File("src/main/res/xml/shortcuts.xml").readText()
        assertTrue("android:targetPackage=\"${BuildConfig.APPLICATION_ID}\"" in shortcuts)
        assertTrue("android:targetClass=\"${ReportActivity::class.java.name}\"" in shortcuts)
    }
}
