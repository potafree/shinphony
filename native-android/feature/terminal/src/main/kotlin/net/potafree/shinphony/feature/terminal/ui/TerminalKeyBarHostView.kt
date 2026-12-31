package net.potafree.shinphony.feature.terminal.ui

import android.content.Context
import android.util.AttributeSet
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout

/**
 * In-window KeyBar host container that strictly blocks focus acquisition so
 * tapping KeyBar keys never steals IME focus from [net.potafree.shinphony.feature.terminal.input.TerminalInputView].
 */
class TerminalKeyBarHostView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : FrameLayout(context, attrs) {

    init {
        enforceNonFocusable()
    }

    override fun setFocusable(focusable: Boolean) {
        super.setFocusable(false)
    }

    override fun setFocusable(focusable: Int) {
        super.setFocusable(NOT_FOCUSABLE)
    }

    override fun setFocusableInTouchMode(focusableInTouchMode: Boolean) {
        super.setFocusableInTouchMode(false)
    }

    override fun setDescendantFocusability(focusability: Int) {
        super.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS)
    }

    override fun addView(child: View?, index: Int, params: ViewGroup.LayoutParams?) {
        child?.let(::stripChildFocusability)
        super.addView(child, index, params)
        enforceNonFocusable()
    }

    fun applyImeTranslationY(translationYPx: Float) {
        translationY = translationYPx
        enforceNonFocusable()
    }

    private fun enforceNonFocusable() {
        super.setFocusable(false)
        super.setFocusableInTouchMode(false)
        super.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS)
    }

    private fun stripChildFocusability(view: View) {
        view.isFocusable = false
        view.isFocusableInTouchMode = false
        if (view is ViewGroup) {
            view.descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
            for (i in 0 until view.childCount) {
                stripChildFocusability(view.getChildAt(i))
            }
        }
    }
}
