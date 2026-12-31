package net.potafree.shinphony.feature.settings

import android.content.Context
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class LicensesCatalogTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun allBundledLicenseNoticesLoadAndContainRequiredAttributions() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val entries = LicenseNoticeCatalog.entries
        assertEquals(12, entries.size)
        val byId = entries.associateBy { it.id }

        val requiredKeywords = mapOf(
            "shinphony" to "GNU AFFERO GENERAL PUBLIC LICENSE",
            "ghostty-vt" to "Mitchell Hashimoto",
            "libssh2" to "Daniel Stenberg",
            "openssl" to "Apache License",
            "md4c" to "Martin Mit",
            "cmermaid" to "Mozilla Public License Version 2.0",
            "tink" to "Google LLC",
            "zxing" to "ZXing authors",
            "firacode-nerd-font" to "SIL OPEN FONT LICENSE",
            "hack-nerd-font" to "BITSTREAM VERA LICENSE",
            "jetbrainsmono-nerd-font" to "JetBrains Mono",
            "meslolgs-nerd-font" to "Apache License",
        )

        for ((id, keyword) in requiredKeywords) {
            val entry = requireNotNull(byId[id]) { "Missing license entry: $id" }
            val text = LicenseNoticeCatalog.loadNoticeText(context, entry)
            assertTrue("License notice for $id must be non-empty", text.isNotBlank())
            assertTrue("License notice for $id must include '$keyword'", text.contains(keyword))
        }
    }

    @Test
    fun tappingLicenseRowDisplaysFullNoticeTextAndReturnsToList() {
        compose.setContent {
            ShinTheme(dark = false) {
                LicensesSheet(onBack = {})
            }
        }
        compose.onNodeWithTag("settings-licenses-sheet").assertIsDisplayed()
        compose.onNodeWithTag("settings-license-row-cmermaid").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-licenses-detail").assertIsDisplayed()
        compose.onNodeWithTag("settings-license-detail-text").assertIsDisplayed()
        compose.onNodeWithTag("settings-license-detail-back").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings-licenses-sheet").assertIsDisplayed()
    }
}
