package net.potafree.shinphony.feature.onboarding

import android.text.InputType
import android.view.View
import android.view.inputmethod.EditorInfo
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
class ServerFormKeyboardOptionsTest {

    @get:Rule
    val compose = createComposeRule()

    private fun captureEditorInfo(view: View, testTag: String): EditorInfo {
        compose.onNodeWithTag(testTag).performScrollTo().assertIsDisplayed().performClick()
        compose.waitForIdle()
        val info = EditorInfo()
        val ic = view.onCreateInputConnection(info)
        assertNotNull("Expected non-null InputConnection for $testTag", ic)
        return info
    }

    @Test
    fun passwordFormFieldsConfigureCjkSafeAsciiUriNumberAndPasswordKeyboardOptions() {
        var hostView: View? = null
        compose.setContent {
            hostView = LocalView.current
            ShinTheme(dark = false) {
                ServerFormScreen(
                    state = ServerFormState(authMethod = SshAuthMethod.PASSWORD),
                    onStateChange = {},
                    onSave = {},
                    onCancel = {},
                )
            }
        }
        val view = requireNotNull(hostView)

        val hostInfo = captureEditorInfo(view, "server-form-host")
        assertEquals(
            InputType.TYPE_CLASS_TEXT,
            hostInfo.inputType and InputType.TYPE_MASK_CLASS,
        )
        assertEquals(
            InputType.TYPE_TEXT_VARIATION_URI,
            hostInfo.inputType and InputType.TYPE_MASK_VARIATION,
        )
        assertEquals(
            0,
            hostInfo.inputType and InputType.TYPE_TEXT_FLAG_AUTO_CORRECT,
        )
        assertEquals(
            EditorInfo.IME_ACTION_NEXT,
            hostInfo.imeOptions and EditorInfo.IME_MASK_ACTION,
        )

        val portInfo = captureEditorInfo(view, "server-form-port")
        assertEquals(
            InputType.TYPE_CLASS_NUMBER,
            portInfo.inputType and InputType.TYPE_MASK_CLASS,
        )
        assertEquals(
            0,
            portInfo.inputType and InputType.TYPE_TEXT_FLAG_AUTO_CORRECT,
        )
        assertEquals(
            EditorInfo.IME_ACTION_NEXT,
            portInfo.imeOptions and EditorInfo.IME_MASK_ACTION,
        )

        val userInfo = captureEditorInfo(view, "server-form-username")
        assertEquals(
            InputType.TYPE_CLASS_TEXT,
            userInfo.inputType and InputType.TYPE_MASK_CLASS,
        )
        assertNotEquals(
            "Username field should request ASCII keyboard (IME_FLAG_FORCE_ASCII)",
            0,
            userInfo.imeOptions and EditorInfo.IME_FLAG_FORCE_ASCII,
        )
        assertEquals(
            0,
            userInfo.inputType and InputType.TYPE_TEXT_FLAG_AUTO_CORRECT,
        )
        assertEquals(
            EditorInfo.IME_ACTION_NEXT,
            userInfo.imeOptions and EditorInfo.IME_MASK_ACTION,
        )

        val passwordInfo = captureEditorInfo(view, "server-form-password")
        assertEquals(
            InputType.TYPE_CLASS_TEXT,
            passwordInfo.inputType and InputType.TYPE_MASK_CLASS,
        )
        assertEquals(
            InputType.TYPE_TEXT_VARIATION_PASSWORD,
            passwordInfo.inputType and InputType.TYPE_MASK_VARIATION,
        )
        assertEquals(
            0,
            passwordInfo.inputType and InputType.TYPE_TEXT_FLAG_AUTO_CORRECT,
        )
    }

    @Test
    fun privateKeyFormFieldsConfigureCjkSafeAsciiAndPasswordKeyboardOptions() {
        var hostView: View? = null
        compose.setContent {
            hostView = LocalView.current
            ShinTheme(dark = false) {
                ServerFormScreen(
                    state = ServerFormState(authMethod = SshAuthMethod.PRIVATE_KEY),
                    onStateChange = {},
                    onSave = {},
                    onCancel = {},
                )
            }
        }
        val view = requireNotNull(hostView)

        val privateKeyInfo = captureEditorInfo(view, "server-form-private-key")
        assertEquals(
            InputType.TYPE_CLASS_TEXT,
            privateKeyInfo.inputType and InputType.TYPE_MASK_CLASS,
        )
        assertTrue(
            "Private key field should request ASCII keyboard (IME_FLAG_FORCE_ASCII)",
            (privateKeyInfo.imeOptions and EditorInfo.IME_FLAG_FORCE_ASCII) != 0,
        )
        assertEquals(
            0,
            privateKeyInfo.inputType and InputType.TYPE_TEXT_FLAG_AUTO_CORRECT,
        )

        val passphraseInfo = captureEditorInfo(view, "server-form-passphrase")
        assertEquals(
            InputType.TYPE_CLASS_TEXT,
            passphraseInfo.inputType and InputType.TYPE_MASK_CLASS,
        )
        assertEquals(
            InputType.TYPE_TEXT_VARIATION_PASSWORD,
            passphraseInfo.inputType and InputType.TYPE_MASK_VARIATION,
        )
        assertEquals(
            0,
            passphraseInfo.inputType and InputType.TYPE_TEXT_FLAG_AUTO_CORRECT,
        )
    }
}
