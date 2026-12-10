package io.github.sarahrogue81.rogue_browser.extensions

import io.github.sarahrogue81.rogue_browser.extensions.FormPostEncoder.Value
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.concurrent.thread

class FormPostTest {
    private fun text(name: String, value: String) = name to Value.Text(value)

    private fun body(e: FormPostEncoder.Encoded?) = String(e!!.body, Charsets.UTF_8)

    @Test
    fun urlencodedMatchesChromium() {
        val e = FormPostEncoder.encode(
            FormPostEncoder.URLENCODED,
            listOf(
                text("q", "a b+c&d=e"),
                text("safe", "*-._~!'()"),
                text("line", "1\n2\r3\r\n4"),
                text("é", "日本 😀"),
                text("lone", "x\uD800y"),
                "file" to Value.File("photo.png", "image/png", 12),
            ),
        )
        assertEquals("application/x-www-form-urlencoded", e!!.contentType)
        assertEquals(
            "q=a+b%2Bc%26d%3De&safe=*-._%7E%21%27%28%29&line=1%0D%0A2%0D%0A3%0D%0A4" +
                "&%C3%A9=%E6%97%A5%E6%9C%AC+%F0%9F%98%80&lone=x%EF%BF%BDy&file=photo.png",
            body(e),
        )
    }

    @Test
    fun textPlainMatchesChromium() {
        val e = FormPostEncoder.encode(
            FormPostEncoder.TEXT_PLAIN,
            listOf(text("a", "1 2"), text("b", "x\ny"), "f" to Value.File("n.txt", "", 3)),
        )
        assertEquals("text/plain", e!!.contentType)
        assertEquals("a=1 2\r\nb=x\r\ny\r\nf=n.txt\r\n", body(e))
    }

    @Test
    fun multipartMatchesChromium() {
        val boundary = "----WebKitFormBoundaryABCDEFGHIJKLMNOP"
        val e = FormPostEncoder.encode(
            FormPostEncoder.MULTIPART,
            listOf(
                text("plain", "v\nw"),
                text("we\"ird\nname", "é"),
                "upload" to Value.File("", "", 0),
                "typed" to Value.File("a\"b.txt", "text/plain", 0),
            ),
            boundary,
        )
        assertEquals("multipart/form-data; boundary=$boundary", e!!.contentType)
        assertEquals(
            "--$boundary\r\nContent-Disposition: form-data; name=\"plain\"\r\n\r\nv\r\nw\r\n" +
                "--$boundary\r\nContent-Disposition: form-data; name=\"we%22ird%0D%0Aname\"\r\n\r\né\r\n" +
                "--$boundary\r\nContent-Disposition: form-data; name=\"upload\"; filename=\"\"\r\n" +
                "Content-Type: application/octet-stream\r\n\r\n\r\n" +
                "--$boundary\r\nContent-Disposition: form-data; name=\"typed\"; filename=\"a%22b.txt\"\r\n" +
                "Content-Type: text/plain\r\n\r\n\r\n" +
                "--$boundary--\r\n",
            body(e),
        )
    }

    @Test
    fun multipartWithAFileToUploadIsLeftToWebView() {
        assertNull(
            FormPostEncoder.encode(FormPostEncoder.MULTIPART, listOf("f" to Value.File("a.png", "image/png", 10))),
        )
    }

    @Test
    fun boundaryLooksLikeChromiums() {
        assertTrue(Regex("^----WebKitFormBoundary[A-Za-z0-9]{16}$").matches(FormPostEncoder.newBoundary()))
    }

    @Test
    fun aReportedBodyIsTakenOnceByItsNavigation() {
        val view = Any()
        val report = JSONObject(
            """{"k":"form","action":"https://sarah-rogue.me/post#frag","enctype":"application/x-www-form-urlencoded",
               "entries":[["a","1"],["f",{"f":"x.txt","t":"","s":0}]]}""",
        )
        assertTrue(FormPostBodies.recordReport(view, report, "https://sarah-rogue.me"))
        // Another WebView's navigation doesn't get it.
        assertNull(FormPostBodies.take(Any(), "https://sarah-rogue.me/post", 0))
        val body = FormPostBodies.take(view, "https://sarah-rogue.me/post", 0)!!
        assertArrayEquals("a=1&f=x.txt".toByteArray(), body.bytes)
        assertEquals("https://sarah-rogue.me", body.origin)
        assertNull(FormPostBodies.take(view, "https://sarah-rogue.me/post", 0))
    }

    @Test
    fun skippedOrMalformedReportsLeaveTheRequestToWebView() {
        val view = Any()
        assertTrue(FormPostBodies.recordReport(view, JSONObject("""{"k":"form","action":"https://e.com/a","skip":true}"""), "https://e.com"))
        val start = System.currentTimeMillis()
        assertNull(FormPostBodies.take(view, "https://e.com/a", 5_000))
        assertTrue("a skipped report isn't waited for", System.currentTimeMillis() - start < 1_000)
        assertTrue(FormPostBodies.recordReport(view, JSONObject("""{"k":"form","action":"https://e.com/b","entries":[[1,2]]}"""), "https://e.com"))
        assertNull(FormPostBodies.take(view, "https://e.com/b", 0))
        // Only http(s) actions.
        assertEquals(false, FormPostBodies.recordReport(view, JSONObject("""{"k":"form","action":"javascript:x","skip":true}"""), "https://e.com"))
    }

    @Test
    fun theNavigationWaitsForAReportStillOnItsWay() {
        val view = Any()
        thread {
            Thread.sleep(100)
            FormPostBodies.record(view, "https://e.com/late", FormPostBodies.Body("text/plain", byteArrayOf(1), "https://e.com"))
        }
        val body = FormPostBodies.take(view, "https://e.com/late", 3_000)
        assertArrayEquals(byteArrayOf(1), body!!.bytes)
    }

    @Test
    fun aPageReportCantReplaceRoguesOwnResubmission() {
        val view = Any()
        val forced = FormPostBodies.Body("text/plain", byteArrayOf(7), "null", forced = true)
        FormPostBodies.record(view, "https://e.com/t", forced)
        // The hop page's empty form reports too.
        FormPostBodies.recordReport(
            view,
            JSONObject("""{"k":"form","action":"https://e.com/t","enctype":"application/x-www-form-urlencoded","entries":[]}"""),
            "https://e.com",
        )
        assertArrayEquals(byteArrayOf(7), FormPostBodies.take(view, "https://e.com/t", 0)!!.bytes)
    }

    @Test
    fun acceptLanguageIsWebViews() {
        // Seen from WebView 158 on a device set to English (UK).
        assertEquals("en-GB,en-US;q=0.9,en;q=0.8", ExtensionPageLoader.acceptLanguage("en-GB"))
        assertEquals("en-US,en;q=0.9", ExtensionPageLoader.acceptLanguage("en-US"))
        assertEquals(
            "fr-FR,fr;q=0.9,de;q=0.8,en-US;q=0.7,en;q=0.6",
            ExtensionPageLoader.acceptLanguage("fr-FR,de"),
        )
    }

    @Test
    fun originBecomesNullOnceARedirectGoesCrossOrigin() {
        val o = "https://a.com"
        assertEquals(o, ExtensionPageLoader.redirectedOrigin(o, "https://a.com/x", "https://a.com/y"))
        assertEquals("null", ExtensionPageLoader.redirectedOrigin(o, "https://a.com/x", "https://b.com/y"))
        // Cross-origin submission, then a redirect within the target's origin.
        assertEquals(o, ExtensionPageLoader.redirectedOrigin(o, "https://b.com/x", "https://b.com/y"))
        assertEquals("null", ExtensionPageLoader.redirectedOrigin("null", "https://b.com/x", "https://a.com/y"))
    }
}
