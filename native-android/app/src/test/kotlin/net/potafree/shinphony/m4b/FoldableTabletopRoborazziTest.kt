package net.potafree.shinphony.m4b

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.ui.TerminalKeyBar
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w673dp-h841dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FoldableTabletopRoborazziTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun foldableTabletopLight() = renderTabletop(dark = false, suffix = "light")

    @Test
    fun foldableTabletopDark() = renderTabletop(dark = true, suffix = "dark")

    private fun renderTabletop(dark: Boolean, suffix: String) {
        compose.setContent {
            val density = LocalDensity.current
            val winW = with(density) { 673.dp.roundToPx() }
            val winH = with(density) { 841.dp.roundToPx() }
            val hingeTop = with(density) { 408.dp.roundToPx() }
            val hingeBottom = with(density) { 432.dp.roundToPx() }
            val posture = FoldablePostureCalculator.calculate(
                features = listOf(
                    FoldingFeatureSpec(
                        isVertical = false,
                        isHalfOpened = true,
                        isSeparating = true,
                        bounds = HingeBoundsPx(0, hingeTop, winW, hingeBottom),
                    ),
                ),
                windowWidthPx = winW,
                windowHeightPx = winH,
            )

            ShinTheme(dark = dark) {
                val palette = ShinTheme.palette
                val termBg = Color(if (dark) 0xFF151716 else 0xFFFAFAFA)
                val termFg = Color(if (dark) 0xFFE6ECE8 else 0xFF1C1F1D)
                val termMuted = Color(if (dark) 0xFF8C9690 else 0xFF6B726D)

                FoldableTabletopTerminalFrame(
                    posture = posture,
                    darkChrome = dark,
                    modifier = Modifier.fillMaxSize(),
                    upperTerminalContent = {
                        Column(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(termBg)
                                .padding(ShinSpacing.lg.dp)
                                .testTag("tabletop-terminal-preview"),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = "studio-mac · tmux:shinphony",
                                    color = termFg,
                                    style = MaterialTheme.typography.titleMedium,
                                )
                                Text(
                                    text = "MOSH · 18 ms",
                                    color = termMuted,
                                    style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                                )
                            }
                            Text(
                                text = "$ ./gradlew :app:testDebugUnitTest",
                                color = termFg,
                                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                            )
                            Text(
                                text = "> Task :core:mosh:test UP-TO-DATE",
                                color = termMuted,
                                style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                            )
                            Text(
                                text = "> Task :feature:settings:testDebugUnitTest UP-TO-DATE",
                                color = termMuted,
                                style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                            )
                            Text(
                                text = "BUILD SUCCESSFUL in 4s",
                                color = termFg,
                                style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                            )
                            Text(
                                text = "$ _",
                                color = termFg,
                                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                            )
                        }
                    },
                    lowerControlsContent = {
                        Column(
                            modifier = Modifier
                                .fillMaxSize()
                                .padding(top = ShinSpacing.sm.dp),
                            verticalArrangement = Arrangement.SpaceBetween,
                        ) {
                            VoiceDictationStatusPill(
                                state = VoiceDictationState(status = VoiceDictationStatus.LISTENING),
                                onStopOrDismiss = {},
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = ShinSpacing.md.dp),
                            )
                            Spacer(modifier = Modifier.weight(1f))
                            TerminalKeyBar(
                                config = TerminalWorkspaceController.defaultKeyBarConfig(),
                                modifierHolds = emptyMap(),
                                onItemTap = {},
                                onModifierLongPress = {},
                                onPinnedActionTap = {},
                            )
                        }
                    },
                )
            }
        }

        compose.onNodeWithTag("foldable-tabletop-upper").assertIsDisplayed()
        compose.onNodeWithTag("foldable-tabletop-hinge").assertIsDisplayed()
        compose.onNodeWithTag("foldable-tabletop-lower").assertIsDisplayed()
        compose.onNodeWithTag("tabletop-terminal-preview").assertIsDisplayed()
        compose.onNodeWithTag("terminal-keybar").assertIsDisplayed()

        // Verify strict hinge clearance: upper bottom <= hinge top, hinge bottom <= lower top!
        val upperBounds = compose.onNodeWithTag("foldable-tabletop-upper").getUnclippedBoundsInRoot()
        val hingeBounds = compose.onNodeWithTag("foldable-tabletop-hinge").getUnclippedBoundsInRoot()
        val lowerBounds = compose.onNodeWithTag("foldable-tabletop-lower").getUnclippedBoundsInRoot()
        assertTrue(
            "Upper viewport bottom (${upperBounds.bottom}) must stay above hinge top (${hingeBounds.top})",
            upperBounds.bottom <= hingeBounds.top + 1.dp,
        )
        assertTrue(
            "Hinge clearance band (${hingeBounds.bottom - hingeBounds.top}) must be > 0dp",
            hingeBounds.bottom > hingeBounds.top,
        )
        assertTrue(
            "Lower deck top (${lowerBounds.top}) must stay below hinge bottom (${hingeBounds.bottom})",
            lowerBounds.top >= hingeBounds.bottom - 1.dp,
        )

        val dir = File(requireNotNull(System.getProperty("shinphony.review.dir")))
        dir.mkdirs()
        val output = File(dir, "foldable-tabletop-$suffix.png")
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi PNG at ${output.absolutePath}" }
    }
}
