package net.potafree.shinphony.screen

import android.view.inputmethod.EditorInfo
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ScreenSoftInputBridgeRobolectricTest {

    @Test
    fun cjkComposingCommitAndSubsequentBackspaceResetsSentinelAndSendsBackspaceKeysym() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val view = ScreenSoftInputBridgeView(context)
        val committed = mutableListOf<String>()
        val keys = mutableListOf<Pair<Long, Boolean>>()
        view.onCommitText = { committed.add(it) }
        view.onKeyEvent = { sym, down -> keys.add(sym to down) }

        val ic = requireNotNull(view.onCreateInputConnection(EditorInfo()))

        // 1. Simulate CJK IME composing ("ni") then committing "你".
        ic.setComposingText("ni", 1)
        ic.commitText("你", 1)

        assertEquals(listOf("你"), committed)
        // After commit, sentinel " " must be restored with cursor at end (index 1) so Backspace never stalls.
        assertEquals(ScreenSoftInputBridgeView.SENTINEL_TEXT, view.text.toString())
        assertEquals(ScreenSoftInputBridgeView.SENTINEL_TEXT.length, view.selectionEnd)

        // 2. Subsequent soft-keyboard Backspace via deleteSurroundingText(1, 0) must send Backspace keysym & keep sentinel!
        ic.deleteSurroundingText(1, 0)

        assertEquals(
            listOf(
                ScreenSoftInputMapper.KEYSYM_BACKSPACE to true,
                ScreenSoftInputMapper.KEYSYM_BACKSPACE to false,
            ),
            keys,
        )
        assertEquals(ScreenSoftInputBridgeView.SENTINEL_TEXT, view.text.toString())
        assertEquals(ScreenSoftInputBridgeView.SENTINEL_TEXT.length, view.selectionEnd)

        // 3. Modern IME deleteSurroundingTextInCodePoints(1, 0) must also forward Backspace & keep sentinel!
        ic.deleteSurroundingTextInCodePoints(1, 0)
        assertEquals(4, keys.size)
        assertEquals(ScreenSoftInputMapper.KEYSYM_BACKSPACE to true, keys[2])
        assertEquals(ScreenSoftInputMapper.KEYSYM_BACKSPACE to false, keys[3])
        assertEquals(ScreenSoftInputBridgeView.SENTINEL_TEXT, view.text.toString())
    }
}
