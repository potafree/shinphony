package net.potafree.shinphony.feature.filesgit

import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebView
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.markdown.MarkdownHtmlRenderer
import net.potafree.shinphony.core.markdown.MarkdownThemeMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class OfflineMarkdownWebViewSecurityTest {

    @Test
    fun applyHardenedSettingsDisablesNetworkFileContentJsDomStorageAndDatabase() {
        val webView = WebView(ApplicationProvider.getApplicationContext())
        OfflineMarkdownWebViewSecurity.applyHardenedSettings(webView.settings)

        assertTrue(webView.settings.blockNetworkLoads)
        assertFalse(webView.settings.allowFileAccess)
        assertFalse(webView.settings.allowContentAccess)
        assertFalse(webView.settings.javaScriptEnabled)
        assertFalse(webView.settings.domStorageEnabled)
        @Suppress("DEPRECATION")
        assertFalse(webView.settings.databaseEnabled)
    }

    @Test
    fun classifyUrlAllowsFragmentAndSafeExternalAndBlocksDangerousSchemes() {
        val mail = listOf("ops", "example.test").joinToString("@")

        assertEquals(
            OfflineLinkDecision.Fragment("section-2"),
            OfflineMarkdownWebViewSecurity.classifyUrl("#section-2"),
        )
        assertEquals(
            OfflineLinkDecision.Fragment("overview"),
            OfflineMarkdownWebViewSecurity.classifyUrl("about:blank#overview"),
        )
        assertEquals(
            OfflineLinkDecision.SafeExternal("https://example.test/docs"),
            OfflineMarkdownWebViewSecurity.classifyUrl("https://example.test/docs"),
        )
        assertEquals(
            OfflineLinkDecision.SafeExternal("http://example.test/guide"),
            OfflineMarkdownWebViewSecurity.classifyUrl("http://example.test/guide"),
        )
        assertEquals(
            OfflineLinkDecision.SafeExternal("mailto:$mail"),
            OfflineMarkdownWebViewSecurity.classifyUrl("mailto:$mail"),
        )

        val dangerous = listOf(
            "javascript:alert(1)",
            "java\tscript:alert(1)",
            "file:///etc/hosts",
            "data:text/html,<script>alert(1)</script>",
            "content://com.example.provider/secret",
            "intent://scan/#Intent;scheme=zxing;end",
            "vbscript:msgbox(1)",
            "",
        )
        for (url in dangerous) {
            assertTrue(
                "Expected '$url' to be blocked",
                OfflineMarkdownWebViewSecurity.classifyUrl(url) is OfflineLinkDecision.Blocked,
            )
        }
    }

    @Test
    fun webViewClientAlwaysOverridesNavigationAndBlocksExternalRequests() {
        val webView = WebView(ApplicationProvider.getApplicationContext())
        val fragments = mutableListOf<String>()
        val safeLinks = mutableListOf<String>()
        val blockedLinks = mutableListOf<String>()

        val client = OfflineMarkdownWebViewSecurity.createHardenedWebViewClient(
            onFragment = { fragments += it },
            onSafeExternalLink = { safeLinks += it },
            onBlockedLink = { blockedLinks += it },
        )

        // Navigation MUST ALWAYS be overridden (returns true for every scheme)
        assertTrue(client.shouldOverrideUrlLoading(webView, fakeRequest("https://example.test/a")))
        assertTrue(client.shouldOverrideUrlLoading(webView, fakeRequest("#heading-1")))
        assertTrue(client.shouldOverrideUrlLoading(webView, fakeRequest("javascript:alert(1)")))
        assertTrue(client.shouldOverrideUrlLoading(webView, fakeRequest("file:///etc/passwd")))
        assertTrue(client.shouldOverrideUrlLoading(webView, fakeRequest("data:text/html,hi")))
        assertTrue(client.shouldOverrideUrlLoading(webView, fakeRequest("content://secret/1")))
        assertTrue(client.shouldOverrideUrlLoading(webView, fakeRequest("intent://evil")))

        assertEquals(listOf("heading-1"), fragments)
        assertEquals(listOf("https://example.test/a"), safeLinks)
        assertEquals(5, blockedLinks.size)

        // External subresource requests return empty 403 response
        val externalResp = client.shouldInterceptRequest(webView, fakeRequest("https://tracker.test/pixel.png"))
        assertNotNull(externalResp)
        assertEquals(403, externalResp!!.statusCode)
        assertEquals(0, externalResp.data.readBytes().size)

        val fileResp = client.shouldInterceptRequest(webView, fakeRequest("file:///etc/passwd"))
        assertNotNull(fileResp)
        assertEquals(403, fileResp!!.statusCode)

        // about:blank document load is permitted
        assertNull(client.shouldInterceptRequest(webView, fakeRequest("about:blank")))
    }

    @Test
    fun loadOfflineHtmlUsesAboutBlankBaseUrlAndStrictCsp() {
        val webView = WebView(ApplicationProvider.getApplicationContext())
        val html = MarkdownHtmlRenderer.render("# Offline Doc", MarkdownThemeMode.LIGHT)

        OfflineMarkdownWebViewSecurity.loadOfflineHtml(webView, html)

        val shadow = Shadows.shadowOf(webView)
        val loaded = shadow.lastLoadDataWithBaseURL
        assertNotNull(loaded)
        assertEquals("about:blank", loaded.baseUrl)
        assertEquals("text/html", loaded.mimeType)
        assertEquals("utf-8", loaded.encoding)
        assertTrue(loaded.data.contains(MarkdownHtmlRenderer.CSP_POLICY))
    }

    private fun fakeRequest(url: String): WebResourceRequest = object : WebResourceRequest {
        override fun getUrl(): Uri = Uri.parse(url)
        override fun isForMainFrame(): Boolean = true
        override fun isRedirect(): Boolean = false
        override fun hasGesture(): Boolean = true
        override fun getMethod(): String = "GET"
        override fun getRequestHeaders(): MutableMap<String, String> = mutableMapOf()
    }
}
