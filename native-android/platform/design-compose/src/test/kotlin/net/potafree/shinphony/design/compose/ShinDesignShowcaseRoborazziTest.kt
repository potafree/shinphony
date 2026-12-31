package net.potafree.shinphony.design.compose

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.unit.dp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.design.ShinRadius
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ShinDesignShowcaseRoborazziTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
    fun captureDesignShowcaseLight() = renderShowcase(dark = false, fileName = "design-showcase-light.png")

    @Test
    @Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-night-xxhdpi")
    fun captureDesignShowcaseDark() = renderShowcase(dark = true, fileName = "design-showcase-dark.png")

    private fun renderShowcase(dark: Boolean, fileName: String) {
        compose.setContent {
            ShinTheme(dark = dark) {
                DesignSystemShowcase()
            }
        }
        val dir = File(requireNotNull(System.getProperty("shinphony.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) {
            "Expected non-empty Roborazzi showcase at ${output.absolutePath}"
        }
    }
}

@Composable
private fun DesignSystemShowcase() {
    val palette = ShinTheme.palette
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground)),
    ) {
        ShinTopBar(
            title = "Studio Mac",
            subtitle = "mosh · 14 ms · ~/repos/shinphony",
            statusTone = ShinStatusTone.Live,
            onBackClick = {},
            backContentDescription = "Back",
            windowInsets = WindowInsets(0),
            trailingActions = {
                ShinIconButton(
                    icon = ShinIcons.Plus,
                    contentDescription = "New",
                    onClick = {},
                )
                ShinIconButton(
                    icon = ShinIcons.Settings,
                    contentDescription = "Settings",
                    onClick = {},
                )
            },
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            // Sheet header preview
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(ShinRadius.groupedCard.dp))
                    .background(Color(palette.groupedCard))
                    .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(ShinRadius.groupedCard.dp)),
            ) {
                ShinSheetHeader(
                    title = "New Session",
                    dismissLabel = "Cancel",
                    onDismiss = {},
                    actionLabel = "Start",
                    onAction = {},
                    showBottomHairline = false,
                )
            }

            // Segmented control
            ShinSegmentedControl(
                options = listOf("New session", "New window"),
                selectedIndex = 0,
                onSelect = {},
            )

            // Inset-grouped section
            ShinGroupedSection(header = "Computers & Security") {
                ShinGroupedRow(
                    title = "SSH Keys",
                    subtitle = "Hardware Ed25519",
                    value = "2 keys",
                    leadingIcon = ShinIcons.Key,
                    leadingIconInBadge = true,
                    showDivider = true,
                    onClick = {},
                )
                ShinGroupedRow(
                    title = "Auth Review",
                    subtitle = "Waiting for approval",
                    leadingContent = {
                        ShinStatusDot(tone = ShinStatusTone.NeedsYou, showRing = true)
                    },
                    trailingContent = {
                        ShinBadge(text = "Needs you", tone = ShinBadgeTone.NeedsYou, leadingDot = true)
                    },
                    showDivider = true,
                    onClick = {},
                )
                ShinGroupedRow(
                    title = "Keep screen awake",
                    leadingIcon = ShinIcons.Shield,
                    leadingIconInBadge = true,
                    trailingContent = {
                        ShinSwitchControl(
                            checked = true,
                            onCheckedChange = null,
                            enforceMinTouchTarget = false,
                        )
                    },
                    onClick = {},
                    showChevron = false,
                    showDivider = false,
                )
            }

            // Buttons row
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ShinPrimaryButton(
                    text = "Connect",
                    onClick = {},
                    modifier = Modifier.weight(1f),
                )
                ShinSecondaryButton(
                    text = "Inspect",
                    onClick = {},
                    modifier = Modifier.weight(1f),
                )
                ShinDestructiveButton(
                    text = "Close",
                    onClick = {},
                    modifier = Modifier.weight(1f),
                )
            }

            // Action pills & status badges strip
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinActionPill(label = "Terminal", icon = ShinIcons.Terminal, selected = true, onClick = {})
                ShinActionPill(label = "Files", icon = ShinIcons.Folder, onClick = {})
                ShinActionPill(label = "Git", icon = ShinIcons.GitBranch, onClick = {})
                ShinBadge(text = "Live", tone = ShinBadgeTone.Live, leadingDot = true)
                ShinBadge(text = "3", tone = ShinBadgeTone.Inverse)
            }

            // Text field (label above, error below)
            ShinTextField(
                value = "studio-mac.local:22",
                onValueChange = {},
                label = "Host address",
                placeholder = "hostname or IP",
                monospace = true,
                leadingIcon = ShinIcons.Computer,
                errorText = "Verify host fingerprint on first connect",
            )

            // Compact empty state
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(ShinRadius.groupedCard.dp))
                    .background(Color(palette.groupedCard))
                    .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(ShinRadius.groupedCard.dp)),
            ) {
                ShinEmptyState(
                    icon = ShinIcons.Computer,
                    title = "No Computers Yet",
                    subtitle = "Pair a Mac or Linux machine to start a session.",
                    primaryActionLabel = "Pair a Computer",
                    onPrimaryAction = {},
                    compact = true,
                )
            }

            // Crisp vector icon contact sheet (all 53 icons visible)
            val icons = ShinIcons.all.values.toList()
            val columns = 14
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(ShinRadius.groupedCard.dp))
                    .background(Color(palette.groupedCard))
                    .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(ShinRadius.groupedCard.dp))
                    .padding(horizontal = 6.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                icons.chunked(columns).forEach { rowIcons ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        rowIcons.forEach { icon ->
                            Box(
                                modifier = Modifier.size(22.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                ShinIcon(imageVector = icon, contentDescription = null, size = 15.dp)
                            }
                        }
                        repeat(columns - rowIcons.size) {
                            Box(modifier = Modifier.size(22.dp))
                        }
                    }
                }
            }
        }
    }
}
