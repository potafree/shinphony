package net.potafree.shinphony.feature.terminal

import android.content.Context
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.feature.terminal.input.TerminalInputView
import net.potafree.shinphony.feature.terminal.ui.TerminalKeyBarHostView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class TerminalKeyBarHostViewTest {

    private val context: Context get() = ApplicationProvider.getApplicationContext()

    @Test
    fun hostViewBlocksDescendantFocusAndNeverStealsFocusFromTerminalInputView() {
        val root = LinearLayout(context)
        val inputView = TerminalInputView(context)
        val keyBarHost = TerminalKeyBarHostView(context)
        val keyButton = Button(context).apply {
            isFocusable = true
            isFocusableInTouchMode = true
        }
        keyBarHost.addView(keyButton)
        root.addView(inputView)
        root.addView(keyBarHost)

        assertEquals(ViewGroup.FOCUS_BLOCK_DESCENDANTS, keyBarHost.descendantFocusability)
        assertFalse(keyBarHost.isFocusable)
        assertFalse(keyBarHost.isFocusableInTouchMode)

        assertTrue(inputView.requestFocus())
        assertTrue(inputView.isFocused)

        // Attempting to focus KeyBar host or its child button must fail and preserve TerminalInputView focus.
        assertFalse(keyBarHost.requestFocus())
        assertFalse(keyButton.requestFocus())
        assertTrue(inputView.isFocused)
    }

    @Test
    fun applyImeTranslationYUpdatesTranslationWithoutAffectingFocusability() {
        val keyBarHost = TerminalKeyBarHostView(context)
        keyBarHost.applyImeTranslationY(-640f)
        assertEquals(-640f, keyBarHost.translationY, 0.01f)
        assertEquals(ViewGroup.FOCUS_BLOCK_DESCENDANTS, keyBarHost.descendantFocusability)
        assertFalse(keyBarHost.isFocusable)
    }
}
