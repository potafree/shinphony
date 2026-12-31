package net.potafree.shinphony.feature.terminal

import android.content.Context
import android.graphics.Insets
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.view.animation.LinearInterpolator
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.feature.terminal.input.TerminalImeInsetsController
import net.potafree.shinphony.feature.terminal.ui.TerminalKeyBarHostView
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class TerminalImeInsetsControllerTest {

    private val context: Context get() = ApplicationProvider.getApplicationContext()

    @Test
    fun onProgressTranslatesKeyBarWithZeroResizesAndOnEndFiresResizeOnce() {
        val keyBar = TerminalKeyBarHostView(context)
        val translations = mutableListOf<Float>()
        val resizes = mutableListOf<Pair<Int, Int>>()

        val controller = TerminalImeInsetsController(
            viewportSizeProvider = { 1080 to 2400 },
            keyBarView = keyBar,
            onImeTranslationChanged = { translations.add(it) },
            onGridResizeReady = { w, h -> resizes.add(w to h) },
        )

        controller.dispatchPrepare(isImeAnimation = true)
        for (frame in 1..60) {
            val imeHeight = frame * 15 // 15..900 px across 60 frames
            controller.dispatchProgress(imeHeight)
        }

        // Strictly ZERO SIGWINCH/grid resizes during onProgress!
        assertEquals(0, resizes.size)
        assertEquals(60, translations.size)
        assertEquals(-900f, keyBar.translationY, 0.01f)
        assertEquals(-900f, translations.last(), 0.01f)

        // Strictly ONE SIGWINCH/grid resize in onEnd!
        controller.dispatchEnd(900)
        assertEquals(listOf(1080 to 1500), resizes)
    }

    @Test
    fun windowInsetsAnimationCallbackEnforcesOnEndOnlySigwinch() {
        val keyBar = TerminalKeyBarHostView(context)
        val resizes = mutableListOf<Pair<Int, Int>>()
        val controller = TerminalImeInsetsController(
            viewportSizeProvider = { 1080 to 2200 },
            keyBarView = keyBar,
            onGridResizeReady = { w, h -> resizes.add(w to h) },
        )

        val callback = controller.createCallback()
        val imeAnim = WindowInsetsAnimation(WindowInsets.Type.ime(), LinearInterpolator(), 250L)
        callback.onPrepare(imeAnim)

        for (step in listOf(200, 450, 720, 840)) {
            val insets = WindowInsets.Builder()
                .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, step))
                .build()
            callback.onProgress(insets, listOf(imeAnim))
            assertEquals(-step.toFloat(), keyBar.translationY, 0.01f)
            assertEquals(0, resizes.size)
        }

        callback.onEnd(imeAnim)
        assertEquals(listOf(1080 to 1360), resizes)
    }

    @Test
    fun nonImeAnimationDoesNotTriggerGridResize() {
        val resizes = mutableListOf<Pair<Int, Int>>()
        val controller = TerminalImeInsetsController(
            viewportSizeProvider = { 1080 to 2200 },
            onGridResizeReady = { w, h -> resizes.add(w to h) },
        )
        val callback = controller.createCallback()
        val statusBarAnim = WindowInsetsAnimation(WindowInsets.Type.statusBars(), LinearInterpolator(), 150L)
        callback.onPrepare(statusBarAnim)
        callback.onEnd(statusBarAnim)
        assertEquals(0, resizes.size)
    }

    @Test
    fun subtractsNavigationBarInsetAndSyncsRestingInsetsWithoutAnimation() {
        val keyBar = TerminalKeyBarHostView(context)
        val translations = mutableListOf<Float>()
        val resizes = mutableListOf<Pair<Int, Int>>()
        val controller = TerminalImeInsetsController(
            viewportSizeProvider = { 1080 to 2200 },
            keyBarView = keyBar,
            onImeTranslationChanged = { translations.add(it) },
            onGridResizeReady = { w, h -> resizes.add(w to h) },
        )

        val callback = controller.createCallback()
        val imeAnim = WindowInsetsAnimation(WindowInsets.Type.ime(), LinearInterpolator(), 250L)
        callback.onPrepare(imeAnim)

        // imeBottom = 900, navBottom = 126 -> effectiveImeBottom = 774 (flush above IME, zero gap).
        val progressInsets = WindowInsets.Builder()
            .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, 900))
            .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, 126))
            .build()
        callback.onProgress(progressInsets, listOf(imeAnim))
        assertEquals(-774f, keyBar.translationY, 0.01f)
        assertEquals(0, resizes.size)

        callback.onEnd(imeAnim)
        assertEquals(listOf(1080 to 1426), resizes)

        // Resting non-animated inset change (e.g. rotation / hardware keyboard detach) updates translation and resizes.
        controller.applyRestingInsets(imeBottomPx = 126, navBottomPx = 126)
        assertEquals(0f, keyBar.translationY, 0.01f)
        assertEquals(listOf(1080 to 1426, 1080 to 2200), resizes)
    }

    @Test
    fun tabletopGeometricOverlapPreservesFullUpperTerminalHeightAndClampsKeyBarLift() {
        val keyBar = TerminalKeyBarHostView(context)
        val resizes = mutableListOf<Pair<Int, Int>>()
        val controller = TerminalImeInsetsController(
            viewportSizeProvider = { 1800 to 960 },
            keyBarView = keyBar,
            onGridResizeReady = { w, h -> resizes.add(w to h) },
            terminalImeOverlapProvider = { 0 }, // IME sits strictly below hinge in lower deck
            maxKeyBarLiftPxProvider = { 620 }, // KeyBar stays below hinge inside lower deck
        )

        controller.dispatchPrepare(isImeAnimation = true)
        controller.dispatchProgress(imeBottomPx = 800, navBottomPx = 100)
        assertEquals(-620f, keyBar.translationY, 0.01f)

        controller.dispatchEnd(finalImeBottomPx = 800, navBottomPx = 100)
        assertEquals(-620f, keyBar.translationY, 0.01f)
        // Upper terminal container suffers ZERO px height reduction!
        assertEquals(listOf(1800 to 960), resizes)
    }
}
