package net.potafree.shinphony.feature.terminal.input

import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsAnimation

class TerminalImeInsetsController(
    private val viewportSizeProvider: () -> Pair<Int, Int>,
    private val keyBarView: View? = null,
    private val onImeTranslationChanged: (Float) -> Unit = {},
    private val onGridResizeReady: (availableWidthPx: Int, availableHeightPx: Int) -> Unit,
    private val terminalImeOverlapProvider: ((effectiveImeBottomPx: Int) -> Int)? = null,
    private val maxKeyBarLiftPxProvider: (() -> Int)? = null,
) {
    private var imeAnimationActive: Boolean = false
    private var lastImeBottomPx: Int = 0
    private var lastNavBottomPx: Int = 0
    private var lastEffectiveImeBottomPx: Int = 0

    fun createCallback(): WindowInsetsAnimation.Callback =
        object : WindowInsetsAnimation.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
            override fun onPrepare(animation: WindowInsetsAnimation) {
                dispatchPrepare((animation.typeMask and WindowInsets.Type.ime()) != 0)
            }

            override fun onProgress(
                insets: WindowInsets,
                runningAnimations: MutableList<WindowInsetsAnimation>,
            ): WindowInsets {
                val hasIme = runningAnimations.any { (it.typeMask and WindowInsets.Type.ime()) != 0 }
                if (hasIme || imeAnimationActive) {
                    val imeBottom = insets.getInsets(WindowInsets.Type.ime()).bottom
                    val navBottom = insets.getInsets(WindowInsets.Type.navigationBars()).bottom
                    dispatchProgress(imeBottom, navBottom)
                }
                return insets
            }

            override fun onEnd(animation: WindowInsetsAnimation) {
                if ((animation.typeMask and WindowInsets.Type.ime()) != 0) {
                    dispatchEnd(lastImeBottomPx, lastNavBottomPx)
                }
            }
        }

    fun attachTo(rootView: View) {
        rootView.setWindowInsetsAnimationCallback(createCallback())
    }

    fun dispatchPrepare(isImeAnimation: Boolean) {
        if (isImeAnimation) {
            imeAnimationActive = true
        }
    }

    fun dispatchProgress(imeBottomPx: Int, navBottomPx: Int = 0) {
        val clampedIme = imeBottomPx.coerceAtLeast(0)
        val clampedNav = navBottomPx.coerceAtLeast(0)
        val effectiveImeBottom = (clampedIme - clampedNav).coerceAtLeast(0)
        lastImeBottomPx = clampedIme
        lastNavBottomPx = clampedNav
        val clampedLift = computeKeyBarLiftPx(effectiveImeBottom)
        val translationY = -clampedLift.toFloat()
        keyBarView?.translationY = translationY
        onImeTranslationChanged(translationY)
    }

    fun dispatchEnd(finalImeBottomPx: Int, navBottomPx: Int = lastNavBottomPx) {
        val clampedIme = finalImeBottomPx.coerceAtLeast(0)
        val clampedNav = navBottomPx.coerceAtLeast(0)
        val effectiveImeBottom = (clampedIme - clampedNav).coerceAtLeast(0)
        lastImeBottomPx = clampedIme
        lastNavBottomPx = clampedNav
        lastEffectiveImeBottomPx = effectiveImeBottom
        val clampedLift = computeKeyBarLiftPx(effectiveImeBottom)
        val translationY = -clampedLift.toFloat()
        keyBarView?.translationY = translationY
        onImeTranslationChanged(translationY)
        if (!imeAnimationActive) return
        imeAnimationActive = false
        val (widthPx, heightPx) = viewportSizeProvider()
        val availableWidth = widthPx.coerceAtLeast(0)
        val terminalOverlap = computeTerminalOverlapPx(effectiveImeBottom)
        val availableHeight = (heightPx - terminalOverlap).coerceAtLeast(0)
        onGridResizeReady(availableWidth, availableHeight)
    }

    fun applyRestingInsets(imeBottomPx: Int, navBottomPx: Int) {
        if (imeAnimationActive) return
        val clampedIme = imeBottomPx.coerceAtLeast(0)
        val clampedNav = navBottomPx.coerceAtLeast(0)
        val effectiveImeBottom = (clampedIme - clampedNav).coerceAtLeast(0)
        val changed = effectiveImeBottom != lastEffectiveImeBottomPx
        lastImeBottomPx = clampedIme
        lastNavBottomPx = clampedNav
        lastEffectiveImeBottomPx = effectiveImeBottom
        val clampedLift = computeKeyBarLiftPx(effectiveImeBottom)
        val translationY = -clampedLift.toFloat()
        keyBarView?.translationY = translationY
        onImeTranslationChanged(translationY)
        if (changed) {
            val (widthPx, heightPx) = viewportSizeProvider()
            val availableWidth = widthPx.coerceAtLeast(0)
            val terminalOverlap = computeTerminalOverlapPx(effectiveImeBottom)
            val availableHeight = (heightPx - terminalOverlap).coerceAtLeast(0)
            onGridResizeReady(availableWidth, availableHeight)
        }
    }

    private fun computeTerminalOverlapPx(effectiveImeBottom: Int): Int =
        terminalImeOverlapProvider?.invoke(effectiveImeBottom)?.coerceAtLeast(0) ?: effectiveImeBottom

    private fun computeKeyBarLiftPx(effectiveImeBottom: Int): Int =
        maxKeyBarLiftPxProvider?.invoke()?.let { cap ->
            effectiveImeBottom.coerceAtMost(cap.coerceAtLeast(0))
        } ?: effectiveImeBottom
}
