package net.potafree.shinphony.feature.filesgit

import android.annotation.SuppressLint
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.viewinterop.AndroidView
import java.io.ByteArrayInputStream
import java.util.Locale
import net.potafree.shinphony.design.compose.ShinTheme

sealed interface OfflineLinkDecision {
    data class Fragment(val fragment: String) : OfflineLinkDecision
    data class SafeExternal(val url: String) : OfflineLinkDecision
    data class Blocked(val url: String) : OfflineLinkDecision
}

/**
 * Security helper for the offline Markdown & Mermaid WebView.
 * Enforces strict zero-network, zero-JS, zero-file-access WebView settings,
 * blocks all subresource network loads with an empty 403 response, and NEVER
 * allows WebView navigation (`shouldOverrideUrlLoading` always returns `true`).
 */
object OfflineMarkdownWebViewSecurity {
    const val BASE_URL: String = "about:blank"
    const val MIME_TYPE: String = "text/html"
    const val ENCODING: String = "utf-8"

    private val SAFE_EXTERNAL_SCHEMES = setOf("https", "http", "mailto")
    private val SAFE_INLINE_DATA_IMAGE_REGEX =
        Regex("^data:image/(png|jpeg|jpg|gif|webp);base64,[A-Za-z0-9+/=\\s]+$", RegexOption.IGNORE_CASE)

    @SuppressLint("SetJavaScriptEnabled")
    fun applyHardenedSettings(settings: WebSettings) {
        settings.blockNetworkLoads = true
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        settings.javaScriptEnabled = false
        settings.domStorageEnabled = false
        @Suppress("DEPRECATION")
        settings.databaseEnabled = false
    }

    fun classifyUrl(rawUrl: String?): OfflineLinkDecision {
        val raw = rawUrl.orEmpty()
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return OfflineLinkDecision.Blocked(raw)
        if (trimmed.any { it.code < 0x20 || it.code == 0x7F }) {
            return OfflineLinkDecision.Blocked(raw)
        }
        val compact = trimmed.filterNot { it.code <= 0x20 || it.code == 0x7F }
        if (compact.isEmpty()) return OfflineLinkDecision.Blocked(raw)

        if (compact.startsWith("#")) {
            val fragment = trimmed.removePrefix("#")
            return if (fragment.isNotEmpty()) {
                OfflineLinkDecision.Fragment(fragment)
            } else {
                OfflineLinkDecision.Blocked(raw)
            }
        }
        if (compact.lowercase(Locale.ROOT).startsWith("about:blank#")) {
            val fragment = trimmed.substringAfter('#')
            return if (fragment.isNotEmpty()) {
                OfflineLinkDecision.Fragment(fragment)
            } else {
                OfflineLinkDecision.Blocked(raw)
            }
        }

        val colonIdx = compact.indexOf(':')
        if (colonIdx <= 0) return OfflineLinkDecision.Blocked(raw)
        val scheme = compact.substring(0, colonIdx).lowercase(Locale.ROOT)
        if (scheme in SAFE_EXTERNAL_SCHEMES) {
            return OfflineLinkDecision.SafeExternal(trimmed)
        }
        return OfflineLinkDecision.Blocked(raw)
    }

    fun isBlockedSubresource(rawUrl: String?): Boolean {
        val trimmed = rawUrl?.trim().orEmpty()
        if (trimmed.isEmpty()) return true
        val lower = trimmed.lowercase(Locale.ROOT)
        if (lower == BASE_URL || lower.startsWith("$BASE_URL#")) return false
        if (SAFE_INLINE_DATA_IMAGE_REGEX.matches(trimmed)) return false
        return true
    }

    fun createBlockedResponse(): WebResourceResponse =
        WebResourceResponse(
            "text/plain",
            ENCODING,
            403,
            "Forbidden",
            emptyMap(),
            ByteArrayInputStream(ByteArray(0)),
        )

    fun createHardenedWebViewClient(
        onFragment: (String) -> Unit = {},
        onSafeExternalLink: (String) -> Unit = {},
        onBlockedLink: (String) -> Unit = {},
    ): WebViewClient = object : WebViewClient() {
        override fun shouldInterceptRequest(
            view: WebView?,
            request: WebResourceRequest?,
        ): WebResourceResponse? {
            val url = request?.url?.toString()
            return if (isBlockedSubresource(url)) createBlockedResponse() else null
        }

        override fun shouldOverrideUrlLoading(
            view: WebView?,
            request: WebResourceRequest?,
        ): Boolean {
            dispatchUrl(request?.url?.toString())
            return true
        }

        @Deprecated("Overrides legacy WebViewClient API to guarantee navigation is always intercepted.")
        @Suppress("OVERRIDE_DEPRECATION")
        override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
            dispatchUrl(url)
            return true
        }

        private fun dispatchUrl(url: String?) {
            when (val decision = classifyUrl(url)) {
                is OfflineLinkDecision.Fragment -> onFragment(decision.fragment)
                is OfflineLinkDecision.SafeExternal -> onSafeExternalLink(decision.url)
                is OfflineLinkDecision.Blocked -> onBlockedLink(decision.url)
            }
        }
    }

    fun loadOfflineHtml(webView: WebView, html: String) {
        webView.loadDataWithBaseURL(BASE_URL, html, MIME_TYPE, ENCODING, null)
    }
}

@Deprecated("Replaced by zero-WebView NativeMarkdownView; retained for source compatibility.")
@Composable
fun OfflineMarkdownWebView(
    html: String,
    onFragment: (String) -> Unit = {},
    onSafeExternalLink: (String) -> Unit = {},
    onBlockedLink: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val bgArgb = Color(ShinTheme.palette.background).toArgb()
    AndroidView(
        modifier = modifier,
        factory = { context ->
            WebView(context).apply {
                setBackgroundColor(bgArgb)
                OfflineMarkdownWebViewSecurity.applyHardenedSettings(settings)
                webViewClient = OfflineMarkdownWebViewSecurity.createHardenedWebViewClient(
                    onFragment = onFragment,
                    onSafeExternalLink = onSafeExternalLink,
                    onBlockedLink = onBlockedLink,
                )
                tag = html
                OfflineMarkdownWebViewSecurity.loadOfflineHtml(this, html)
            }
        },
        update = { webView ->
            webView.setBackgroundColor(bgArgb)
            webView.webViewClient = OfflineMarkdownWebViewSecurity.createHardenedWebViewClient(
                onFragment = onFragment,
                onSafeExternalLink = onSafeExternalLink,
                onBlockedLink = onBlockedLink,
            )
            if (webView.tag != html) {
                webView.tag = html
                OfflineMarkdownWebViewSecurity.loadOfflineHtml(webView, html)
            }
        },
        onRelease = { webView ->
            webView.stopLoading()
            webView.destroy()
        },
    )
}
