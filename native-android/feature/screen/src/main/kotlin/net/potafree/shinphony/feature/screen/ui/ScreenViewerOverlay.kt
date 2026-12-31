package net.potafree.shinphony.feature.screen.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlin.math.hypot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.screenproto.ScreenHostDesktopState
import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenPoint
import net.potafree.shinphony.core.screenproto.ScreenQualityPreset
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.screen.ScreenActiveSheet
import net.potafree.shinphony.feature.screen.ScreenConnectionPhase
import net.potafree.shinphony.feature.screen.ScreenSessionController
import net.potafree.shinphony.feature.screen.ScreenUiState
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window remote screen viewer container (`Box` overlays — ZERO Popup, Dialog, or ModalBottomSheet).
 * Matches iOS `ScreenViewController`, `ScreenControlsToolbarView`, `ScreenKeyStripView`, and
 * cross-platform adaptive posture contracts:
 * - Compact / Medium flat: top HUD capsule + bottom floating controls stack (max 420dp)
 * - Expanded landscape tablet (`>= 840dp` flat): spacious centered bottom pill dock with generous safe margins
 * - Foldable Book (`bookHingeWidthDp > 0`): ports `ScreenHUDPlacement.slot` math so 0 floating controls
 *   intersect `[bookHingeLeftDp, bookHingeLeftDp + bookHingeWidthDp]`
 * - Foldable Tabletop (`tabletopHingeTopDp > 0`): upper pane = live video + HUD/banners ONLY;
 *   non-interactive hinge dead zone; lower pane = dedicated Trackpad surface + 2-row Control Dock + ScreenKeyStrip
 * - Mouse / Trackpad pointer support: hover cursor move, secondary click (right-click), mouse wheel scroll,
 *   `PointerIcon.Crosshair` over canvas/trackpad and `PointerIcon.Hand` over dock/KeyStrip.
 */
@Composable
fun ScreenViewerOverlay(
    controller: ScreenSessionController,
    darkChrome: Boolean,
    modifier: Modifier = Modifier,
    clipboardProvider: () -> String? = { null },
    onVoiceInput: () -> Unit = {},
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    tabletopHingeTopDp: Dp = 0.dp,
    tabletopHingeHeightDp: Dp = 0.dp,
    videoSurfaceSlot: @Composable () -> Unit,
) {
    val state by controller.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val mapper = remember(controller) {
        ScreenGestureMapper(
            viewport = controller.viewport,
            trackpad = controller.trackpad,
            inputMode = state.inputMode,
        )
    }
    mapper.inputMode = state.inputMode

    val tabletopTrackpadMapper = remember(controller) {
        ScreenGestureMapper(
            viewport = controller.viewport,
            trackpad = controller.trackpad,
            inputMode = ScreenInputMode.TRACKPAD,
        )
    }

    ShinTheme(dark = darkChrome) {
        val palette = ShinTheme.palette
        BoxWithConstraints(
            modifier = modifier
                .fillMaxSize()
                .background(Color(palette.background))
                .testTag("screen-viewer-overlay"),
        ) {
            val posture = ScreenHingePlacement.resolvePosture(
                viewWidthDp = maxWidth.value,
                viewHeightDp = maxHeight.value,
                bookHingeLeftDp = bookHingeLeftDp.value,
                bookHingeWidthDp = bookHingeWidthDp.value,
                tabletopHingeTopDp = tabletopHingeTopDp.value,
                tabletopHingeHeightDp = tabletopHingeHeightDp.value,
            )
            val isWideTablet = ScreenHingePlacement.isWideLandscapeTablet(
                viewWidthDp = maxWidth.value,
                hasBookHinge = posture == ScreenPosture.BOOK,
                hasTabletopHinge = posture == ScreenPosture.TABLETOP,
            )

            when (posture) {
                ScreenPosture.TABLETOP -> {
                    val geo = ScreenHingePlacement.computeTabletopGeometry(
                        viewHeightDp = maxHeight.value,
                        tabletopHingeTopDp = tabletopHingeTopDp.value,
                        tabletopHingeHeightDp = tabletopHingeHeightDp.value,
                    )
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .testTag("screen-tabletop-layout"),
                    ) {
                        // Upper pane: live aspect-fit video canvas + top HUD & locked/notice banners ONLY.
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(geo.upperPaneHeightDp.dp)
                                .testTag("screen-tabletop-upper"),
                        ) {
                            ScreenVideoGestureSurface(
                                controller = controller,
                                state = state,
                                mapper = mapper,
                                scope = scope,
                                videoSurfaceSlot = videoSurfaceSlot,
                                modifier = Modifier.fillMaxSize(),
                            )
                            ScreenTopOverlayStack(
                                state = state,
                                onDismissClipboard = { controller.dismissClipboardNotice() },
                                modifier = Modifier
                                    .align(Alignment.TopCenter)
                                    .fillMaxWidth()
                                    .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp),
                            )
                        }

                        // Non-interactive hinge dead zone with subtle hairlines & centered handle.
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(geo.hingeBandHeightDp.dp)
                                .background(Color(palette.sidebar))
                                .testTag("screen-tabletop-hinge"),
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                modifier = Modifier
                                    .align(Alignment.TopCenter)
                                    .fillMaxWidth()
                                    .height(0.5.dp)
                                    .background(Color(palette.hairline)),
                            )
                            Box(
                                modifier = Modifier
                                    .width(44.dp)
                                    .height(3.dp)
                                    .background(
                                        color = Color(palette.tertiary).copy(alpha = 0.45f),
                                        shape = RoundedCornerShape(2.dp),
                                    ),
                            )
                            Box(
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .fillMaxWidth()
                                    .height(0.5.dp)
                                    .background(Color(palette.hairline)),
                            )
                        }

                        // Lower pane: dedicated Trackpad surface + ScreenKeyStrip + 2-row Control Dock.
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f)
                                .background(Color(palette.background))
                                .imePadding()
                                .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp)
                                .testTag("screen-tabletop-lower"),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            ScreenTabletopTrackpadSurface(
                                controller = controller,
                                mapper = tabletopTrackpadMapper,
                                scope = scope,
                                modifier = Modifier
                                    .weight(1f)
                                    .widthIn(max = 560.dp)
                                    .fillMaxWidth()
                                    .testTag("screen-tabletop-trackpad"),
                            )

                            if (state.activeSheet == ScreenActiveSheet.NONE) {
                                Column(
                                    modifier = Modifier
                                        .widthIn(max = 460.dp)
                                        .fillMaxWidth()
                                        .testTag("screen-controls-stack"),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    ScreenKeyStrip(
                                        modifiers = state.stickyModifiers,
                                        onKeyTap = { key -> scope.launch { controller.tapSpecialKey(key) } },
                                        onModifierLongPress = { key -> controller.longPressModifier(key) },
                                    )
                                    ScreenFloatingToolbar(
                                        state = state,
                                        wideTabletStyle = false,
                                        onToggleCollapsed = { controller.toggleToolbarCollapsed() },
                                        onToggleInputMode = { controller.toggleInputMode() },
                                        onCycleQuality = { scope.launch { controller.cycleQualityPreset() } },
                                        onOpenQuality = { controller.openQualitySheet() },
                                        onToggleKeyboard = { controller.toggleKeyboardVisible() },
                                        onSyncClipboard = {
                                            val text = clipboardProvider()
                                            if (!text.isNullOrEmpty()) {
                                                scope.launch { controller.sendClipboard(text) }
                                            }
                                        },
                                        onRequestVoice = onVoiceInput,
                                        onResetZoom = { scope.launch { controller.resetZoom() } },
                                        onOpenStatus = { controller.openSetupSheet() },
                                        onDisconnect = { scope.launch { controller.disconnect() } },
                                    )
                                }
                            }
                        }
                    }
                }

                ScreenPosture.BOOK -> {
                    val slot = ScreenHingePlacement.widestHorizontalSlot(
                        viewWidthDp = maxWidth.value,
                        bookHingeLeftDp = bookHingeLeftDp.value,
                        bookHingeWidthDp = bookHingeWidthDp.value,
                    )
                    val slotControlsMaxWidth = minOf(420f, (slot.widthDp - 24f).coerceAtLeast(160f)).dp

                    // Full-bleed video surface underneath.
                    ScreenVideoGestureSurface(
                        controller = controller,
                        state = state,
                        mapper = mapper,
                        scope = scope,
                        videoSurfaceSlot = videoSurfaceSlot,
                        modifier = Modifier.fillMaxSize(),
                    )

                    // Subtle non-interactive vertical hinge dead zone marker.
                    Box(
                        modifier = Modifier
                            .offset(x = bookHingeLeftDp)
                            .width(bookHingeWidthDp)
                            .fillMaxHeight()
                            .background(Color(palette.sidebar).copy(alpha = 0.55f))
                            .testTag("screen-book-hinge-gap"),
                    ) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.CenterStart)
                                .width(0.5.dp)
                                .fillMaxHeight()
                                .background(Color(palette.hairline)),
                        )
                        Box(
                            modifier = Modifier
                                .align(Alignment.CenterEnd)
                                .width(0.5.dp)
                                .fillMaxHeight()
                                .background(Color(palette.hairline)),
                        )
                    }

                    // All floating HUD, banners, dock, and KeyStrip constrained strictly inside widest slot.
                    Box(
                        modifier = Modifier
                            .offset(x = slot.startDp.dp)
                            .width(slot.widthDp.dp)
                            .fillMaxHeight()
                            .testTag("screen-book-controls-slot"),
                    ) {
                        ScreenTopOverlayStack(
                            state = state,
                            onDismissClipboard = { controller.dismissClipboardNotice() },
                            modifier = Modifier
                                .align(Alignment.TopCenter)
                                .fillMaxWidth()
                                .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.md.dp),
                        )

                        if (state.activeSheet == ScreenActiveSheet.NONE) {
                            Column(
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .imePadding()
                                    .widthIn(max = slotControlsMaxWidth)
                                    .fillMaxWidth()
                                    .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.md.dp)
                                    .testTag("screen-controls-stack"),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                            ) {
                                if (state.isKeyboardVisible) {
                                    ScreenKeyStrip(
                                        modifiers = state.stickyModifiers,
                                        onKeyTap = { key -> scope.launch { controller.tapSpecialKey(key) } },
                                        onModifierLongPress = { key -> controller.longPressModifier(key) },
                                    )
                                }
                                ScreenFloatingToolbar(
                                    state = state,
                                    wideTabletStyle = false,
                                    onToggleCollapsed = { controller.toggleToolbarCollapsed() },
                                    onToggleInputMode = { controller.toggleInputMode() },
                                    onCycleQuality = { scope.launch { controller.cycleQualityPreset() } },
                                    onOpenQuality = { controller.openQualitySheet() },
                                    onToggleKeyboard = { controller.toggleKeyboardVisible() },
                                    onSyncClipboard = {
                                        val text = clipboardProvider()
                                        if (!text.isNullOrEmpty()) {
                                            scope.launch { controller.sendClipboard(text) }
                                        }
                                    },
                                    onRequestVoice = onVoiceInput,
                                    onResetZoom = { scope.launch { controller.resetZoom() } },
                                    onOpenStatus = { controller.openSetupSheet() },
                                    onDisconnect = { scope.launch { controller.disconnect() } },
                                )
                            }
                        }
                    }
                }

                ScreenPosture.FLAT -> {
                    // 1. Caller's video surface underneath the gesture & pointer surface.
                    ScreenVideoGestureSurface(
                        controller = controller,
                        state = state,
                        mapper = mapper,
                        scope = scope,
                        videoSurfaceSlot = videoSurfaceSlot,
                        modifier = Modifier.fillMaxSize(),
                    )

                    // 2. Top HUD capsule + desktop locked/secure & clipboard notices.
                    ScreenTopOverlayStack(
                        state = state,
                        onDismissClipboard = { controller.dismissClipboardNotice() },
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .fillMaxWidth()
                            .padding(
                                horizontal = if (isWideTablet) 24.dp else ShinSpacing.md.dp,
                                vertical = if (isWideTablet) 16.dp else ShinSpacing.md.dp,
                            ),
                    )

                    // 3. Bottom floating controls stack (spacious pill dock on >= 840dp flat tablet).
                    if (state.activeSheet == ScreenActiveSheet.NONE) {
                        Column(
                            modifier = Modifier
                                .align(Alignment.BottomCenter)
                                .imePadding()
                                .widthIn(max = if (isWideTablet) 560.dp else 420.dp)
                                .fillMaxWidth()
                                .padding(
                                    horizontal = if (isWideTablet) 24.dp else ShinSpacing.md.dp,
                                    vertical = if (isWideTablet) 20.dp else ShinSpacing.md.dp,
                                )
                                .testTag("screen-controls-stack"),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                        ) {
                            if (state.isKeyboardVisible) {
                                ScreenKeyStrip(
                                    modifiers = state.stickyModifiers,
                                    onKeyTap = { key -> scope.launch { controller.tapSpecialKey(key) } },
                                    onModifierLongPress = { key -> controller.longPressModifier(key) },
                                )
                            }

                            ScreenFloatingToolbar(
                                state = state,
                                wideTabletStyle = isWideTablet,
                                onToggleCollapsed = { controller.toggleToolbarCollapsed() },
                                onToggleInputMode = { controller.toggleInputMode() },
                                onCycleQuality = { scope.launch { controller.cycleQualityPreset() } },
                                onOpenQuality = { controller.openQualitySheet() },
                                onToggleKeyboard = { controller.toggleKeyboardVisible() },
                                onSyncClipboard = {
                                    val text = clipboardProvider()
                                    if (!text.isNullOrEmpty()) {
                                        scope.launch { controller.sendClipboard(text) }
                                    }
                                },
                                onRequestVoice = onVoiceInput,
                                onResetZoom = { scope.launch { controller.resetZoom() } },
                                onOpenStatus = { controller.openSetupSheet() },
                                onDisconnect = { scope.launch { controller.disconnect() } },
                            )
                        }
                    }
                }
            }

            // 4. In-window Setup / Status sheet (never a Dialog/Popup/ModalBottomSheet).
            if (state.activeSheet == ScreenActiveSheet.SETUP_STATUS) {
                ScreenHostStatusSheet(
                    state = state,
                    offeredAction = controller.offeredSetupAction(),
                    onSetupAction = { action -> scope.launch { controller.performSetupAction(action) } },
                    onRefresh = { scope.launch { controller.refreshHostStatus() } },
                    onRetry = { scope.launch { controller.connect() } },
                    onDisconnect = { scope.launch { controller.disconnect() } },
                    onDismiss = { controller.dismissSheet() },
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }

            // 5. In-window Quality & UDP Fast Path sheet.
            if (state.activeSheet == ScreenActiveSheet.QUALITY) {
                ScreenQualitySheet(
                    state = state,
                    onSelectPreset = { preset -> scope.launch { controller.selectQualityPreset(preset) } },
                    onToggleUdp = { scope.launch { controller.toggleUdpEnabled() } },
                    onDismiss = { controller.dismissSheet() },
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }
        }
    }
}

@Composable
private fun ScreenVideoGestureSurface(
    controller: ScreenSessionController,
    state: ScreenUiState,
    mapper: ScreenGestureMapper,
    scope: CoroutineScope,
    videoSurfaceSlot: @Composable () -> Unit,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .pointerHoverIcon(PointerIcon.Crosshair)
            .onSizeChanged { size ->
                if (size.width > 0 && size.height > 0) {
                    val fw = maxOf(1, state.frameWidth)
                    val fh = maxOf(1, state.frameHeight)
                    mapper.resize(
                        viewSize = ScreenSize(size.width.toFloat(), size.height.toFloat()),
                        frameSize = ScreenSize(fw.toFloat(), fh.toFloat()),
                    )
                }
            }
            .pointerInput(controller) {
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull() ?: continue
                        val pos = ScreenPoint(change.position.x, change.position.y)
                        when (event.type) {
                            PointerEventType.Move -> {
                                if (change.type == PointerType.Mouse && !change.pressed) {
                                    val out = mapper.onPointerHover(pos)
                                    if (out.isNotEmpty()) {
                                        scope.launch { controller.handleGestureEvents(out) }
                                    }
                                }
                            }
                            PointerEventType.Scroll -> {
                                val delta = change.scrollDelta
                                val out = mapper.onMouseWheel(pos, delta.x, delta.y)
                                if (out.isNotEmpty()) {
                                    scope.launch { controller.handleGestureEvents(out) }
                                    change.consume()
                                }
                            }
                            PointerEventType.Press -> {
                                if (event.buttons.isSecondaryPressed) {
                                    val out = mapper.onSecondaryClick(pos)
                                    if (out.isNotEmpty()) {
                                        scope.launch { controller.handleGestureEvents(out) }
                                        change.consume()
                                    }
                                }
                            }
                            else -> Unit
                        }
                    }
                }
            }
            .pointerInput(controller) {
                awaitEachGesture {
                    val firstDown = awaitFirstDown(requireUnconsumed = false)
                    if (currentEvent.buttons.isSecondaryPressed) {
                        return@awaitEachGesture
                    }
                    val startPos = ScreenPoint(firstDown.position.x, firstDown.position.y)
                    var maxPointers = 1
                    var movedTotal = 0f
                    var dragStarted = false
                    var lastPos = startPos
                    var lastCentroid = startPos
                    var lastTimeMs = firstDown.uptimeMillis

                    while (true) {
                        val event = awaitPointerEvent()
                        val pressed = event.changes.filter { it.pressed }
                        if (pressed.isEmpty()) {
                            val out = when {
                                maxPointers >= 2 && movedTotal <= TAP_SLOP_PX ->
                                    mapper.onTwoFingerTap(lastCentroid)
                                maxPointers == 1 && !dragStarted && movedTotal <= TAP_SLOP_PX ->
                                    mapper.onSingleTap(lastPos)
                                dragStarted ->
                                    mapper.onSingleDragEnd(lastPos)
                                else -> emptyList()
                            }
                            if (out.isNotEmpty()) {
                                scope.launch { controller.handleGestureEvents(out) }
                            }
                            break
                        }

                        if (pressed.size >= 2) {
                            maxPointers = maxOf(maxPointers, pressed.size)
                            val centroidOff = event.calculateCentroid(useCurrent = true)
                            val centroid = ScreenPoint(centroidOff.x, centroidOff.y)
                            val panOff = event.calculatePan()
                            val zoom = event.calculateZoom()
                            movedTotal += hypot(panOff.x.toDouble(), panOff.y.toDouble()).toFloat()
                            lastCentroid = centroid
                            if (movedTotal > TAP_SLOP_PX || zoom != 1f) {
                                val out = mapper.onTwoFingerTransform(
                                    centroid = centroid,
                                    panDelta = ScreenPoint(panOff.x, panOff.y),
                                    zoomFactor = zoom,
                                )
                                if (out.isNotEmpty()) {
                                    scope.launch { controller.handleGestureEvents(out) }
                                }
                            }
                            event.changes.forEach { it.consume() }
                        } else if (maxPointers == 1) {
                            val ch = pressed.first()
                            val cur = ScreenPoint(ch.position.x, ch.position.y)
                            val dx = cur.x - lastPos.x
                            val dy = cur.y - lastPos.y
                            val dt = maxOf(1L, ch.uptimeMillis - lastTimeMs)
                            movedTotal += hypot(dx.toDouble(), dy.toDouble()).toFloat()
                            lastPos = cur
                            lastTimeMs = ch.uptimeMillis
                            if (movedTotal > TAP_SLOP_PX) {
                                val out = if (!dragStarted) {
                                    dragStarted = true
                                    mapper.onSingleDragStart(startPos) +
                                        mapper.onSingleDrag(cur, ScreenPoint(dx, dy), dtMs = dt)
                                } else {
                                    mapper.onSingleDrag(cur, ScreenPoint(dx, dy), dtMs = dt)
                                }
                                if (out.isNotEmpty()) {
                                    scope.launch { controller.handleGestureEvents(out) }
                                }
                                ch.consume()
                            }
                        }
                    }
                }
            }
            .testTag("screen-video-gesture-layer"),
    ) {
        videoSurfaceSlot()
    }
}

@Composable
private fun ScreenTabletopTrackpadSurface(
    controller: ScreenSessionController,
    mapper: ScreenGestureMapper,
    scope: CoroutineScope,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val padShape = RoundedCornerShape(16.dp)
    val padBg = Color(if (isDark) palette.groupedCard else palette.surface)

    Box(
        modifier = modifier
            .clip(padShape)
            .background(padBg)
            .border(0.5.dp, Color(palette.hairline), padShape)
            .pointerHoverIcon(PointerIcon.Crosshair)
            .pointerInput(controller) {
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull() ?: continue
                        val pos = ScreenPoint(change.position.x, change.position.y)
                        when (event.type) {
                            PointerEventType.Scroll -> {
                                val delta = change.scrollDelta
                                val out = mapper.onMouseWheel(pos, delta.x, delta.y)
                                if (out.isNotEmpty()) {
                                    scope.launch { controller.handleGestureEvents(out) }
                                    change.consume()
                                }
                            }
                            PointerEventType.Press -> {
                                if (event.buttons.isSecondaryPressed) {
                                    val out = mapper.onTwoFingerTap(pos)
                                    if (out.isNotEmpty()) {
                                        scope.launch { controller.handleGestureEvents(out) }
                                        change.consume()
                                    }
                                }
                            }
                            else -> Unit
                        }
                    }
                }
            }
            .pointerInput(controller) {
                awaitEachGesture {
                    val firstDown = awaitFirstDown(requireUnconsumed = false)
                    if (currentEvent.buttons.isSecondaryPressed) {
                        return@awaitEachGesture
                    }
                    val startPos = ScreenPoint(firstDown.position.x, firstDown.position.y)
                    var maxPointers = 1
                    var movedTotal = 0f
                    var dragStarted = false
                    var lastPos = startPos
                    var lastCentroid = startPos
                    var lastTimeMs = firstDown.uptimeMillis

                    while (true) {
                        val event = awaitPointerEvent()
                        val pressed = event.changes.filter { it.pressed }
                        if (pressed.isEmpty()) {
                            val out = when {
                                maxPointers >= 2 && movedTotal <= TAP_SLOP_PX ->
                                    mapper.onTwoFingerTap(lastCentroid)
                                maxPointers == 1 && !dragStarted && movedTotal <= TAP_SLOP_PX ->
                                    mapper.onSingleTap(lastPos)
                                dragStarted ->
                                    mapper.onSingleDragEnd(lastPos)
                                else -> emptyList()
                            }
                            if (out.isNotEmpty()) {
                                scope.launch { controller.handleGestureEvents(out) }
                            }
                            break
                        }

                        if (pressed.size >= 2) {
                            maxPointers = maxOf(maxPointers, pressed.size)
                            val centroidOff = event.calculateCentroid(useCurrent = true)
                            val centroid = ScreenPoint(centroidOff.x, centroidOff.y)
                            val panOff = event.calculatePan()
                            movedTotal += hypot(panOff.x.toDouble(), panOff.y.toDouble()).toFloat()
                            lastCentroid = centroid
                            if (movedTotal > TAP_SLOP_PX) {
                                val out = mapper.onTwoFingerScroll(centroid, dx = panOff.x, dy = panOff.y)
                                if (out.isNotEmpty()) {
                                    scope.launch { controller.handleGestureEvents(out) }
                                }
                            }
                            event.changes.forEach { it.consume() }
                        } else if (maxPointers == 1) {
                            val ch = pressed.first()
                            val cur = ScreenPoint(ch.position.x, ch.position.y)
                            val dx = cur.x - lastPos.x
                            val dy = cur.y - lastPos.y
                            val dt = maxOf(1L, ch.uptimeMillis - lastTimeMs)
                            movedTotal += hypot(dx.toDouble(), dy.toDouble()).toFloat()
                            lastPos = cur
                            lastTimeMs = ch.uptimeMillis
                            if (movedTotal > TAP_SLOP_PX) {
                                val out = if (!dragStarted) {
                                    dragStarted = true
                                    mapper.onSingleDragStart(startPos) +
                                        mapper.onSingleDrag(cur, ScreenPoint(dx, dy), dtMs = dt)
                                } else {
                                    mapper.onSingleDrag(cur, ScreenPoint(dx, dy), dtMs = dt)
                                }
                                if (out.isNotEmpty()) {
                                    scope.launch { controller.handleGestureEvents(out) }
                                }
                                ch.consume()
                            }
                        }
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ShinIcon(
                imageVector = ShinIcons.Touchpad,
                contentDescription = null,
                tint = Color(palette.tertiary),
                size = 18.dp,
            )
            Text(
                text = stringResource(ShinStrings.ScreenToolbarTrackpad.resourceId),
                color = Color(palette.tertiary),
                style = ShinTheme.typography.footnote,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun ScreenTopOverlayStack(
    state: ScreenUiState,
    onDismissClipboard: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp),
    ) {
        if (state.activeSheet == ScreenActiveSheet.NONE &&
            (state.hostName.isNotBlank() || state.frameWidth > 0)
        ) {
            ScreenTopHudCapsule(state = state)
        }

        if (state.desktopState == ScreenHostDesktopState.LOCKED ||
            state.desktopState == ScreenHostDesktopState.SECURE
        ) {
            val bannerRes = if (state.desktopState == ScreenHostDesktopState.LOCKED) {
                ShinStrings.ScreenStatusDesktopLocked
            } else {
                ShinStrings.ScreenStatusDesktopSecure
            }
            DesktopNoticeBanner(
                text = stringResource(bannerRes.resourceId),
                tone = ShinStatusTone.NeedsYou,
                testTag = "screen-desktop-state-banner",
            )
        }
        if (state.clipboardSentNotice) {
            DesktopNoticeBanner(
                text = stringResource(ShinStrings.ScreenClipboardSent.resourceId),
                tone = ShinStatusTone.Live,
                testTag = "screen-clipboard-sent-banner",
                onClick = onDismissClipboard,
            )
        }
    }
}

@Composable
private fun ScreenTopHudCapsule(
    state: ScreenUiState,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val containerColor = Color(if (isDark) palette.groupedCard else palette.surface).copy(alpha = 0.90f)

    val dotTone = when {
        state.phase == ScreenConnectionPhase.PAUSED ||
            state.phase == ScreenConnectionPhase.CONNECTING ||
            state.phase == ScreenConnectionPhase.CHECKING -> ShinStatusTone.Idle
        state.qualityPreset == ScreenQualityPreset.DATA_SAVER -> ShinStatusTone.NeedsYou
        else -> ShinStatusTone.Live
    }

    val qualityLabel = stringResource(qualityPresetLabelRes(state.qualityPreset).resourceId)
    val pausedLabel = stringResource(ShinStrings.ScreenPaused.resourceId)
    val parts = buildList {
        if (state.hostName.isNotBlank()) add(state.hostName)
        if (state.phase == ScreenConnectionPhase.PAUSED) {
            add(pausedLabel)
        } else {
            if (state.frameWidth > 0 && state.frameHeight > 0) {
                add("${state.frameWidth}\u00D7${state.frameHeight}")
            }
            add(qualityLabel)
        }
    }
    val hudText = parts.joinToString("  \u00B7  ")

    Row(
        modifier = modifier
            .widthIn(max = 360.dp)
            .clip(CircleShape)
            .background(containerColor)
            .border(0.5.dp, Color(palette.hairline), CircleShape)
            .padding(horizontal = 14.dp, vertical = 8.dp)
            .testTag("screen-hud-capsule"),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ShinStatusDot(
            tone = dotTone,
            size = 7.dp,
            modifier = Modifier.testTag("screen-hud-status-dot"),
        )
        Text(
            text = hudText,
            color = Color(palette.text),
            style = ShinTheme.typography.monoMeta,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun DesktopNoticeBanner(
    text: String,
    tone: ShinStatusTone,
    testTag: String,
    onClick: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val containerColor = Color(if (ShinTheme.dark) palette.groupedCard else palette.surface).copy(alpha = 0.94f)
    val clickMod = if (onClick != null) {
        Modifier
            .pointerHoverIcon(PointerIcon.Hand)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = onClick,
            )
    } else {
        Modifier
    }
    Row(
        modifier = Modifier
            .widthIn(max = 360.dp)
            .clip(CircleShape)
            .background(containerColor)
            .border(0.5.dp, Color(palette.hairline), CircleShape)
            .then(clickMod)
            .padding(horizontal = 14.dp, vertical = 8.dp)
            .testTag(testTag),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ShinStatusDot(tone = tone, size = 7.dp)
        Text(
            text = text,
            color = Color(palette.text),
            style = ShinTheme.typography.footnote,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ScreenFloatingToolbar(
    state: ScreenUiState,
    wideTabletStyle: Boolean,
    onToggleCollapsed: () -> Unit,
    onToggleInputMode: () -> Unit,
    onCycleQuality: () -> Unit,
    onOpenQuality: () -> Unit,
    onToggleKeyboard: () -> Unit,
    onSyncClipboard: () -> Unit,
    onRequestVoice: () -> Unit,
    onResetZoom: () -> Unit,
    onOpenStatus: () -> Unit,
    onDisconnect: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val dockBg = Color(if (isDark) palette.groupedCard else palette.surface).copy(alpha = 0.96f)

    val inputModeRes = if (state.inputMode == ScreenInputMode.TRACKPAD) {
        ShinStrings.ScreenToolbarTrackpad
    } else {
        ShinStrings.ScreenToolbarDirectTouch
    }
    val inputModeIcon = if (state.inputMode == ScreenInputMode.TRACKPAD) {
        ShinIcons.Touchpad
    } else {
        ShinIcons.Hand
    }
    val qualityRes = qualityPresetLabelRes(state.qualityPreset)

    if (state.isToolbarCollapsed) {
        Box(
            modifier = modifier
                .clip(CircleShape)
                .background(dockBg)
                .border(0.5.dp, Color(palette.hairline), CircleShape)
                .testTag("screen-viewer-toolbar"),
        ) {
            Box(modifier = Modifier.testTag("screen-toolbar-collapsed")) {
                Row(
                    modifier = Modifier
                        .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                        .clip(CircleShape)
                        .pointerHoverIcon(PointerIcon.Hand)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = onToggleCollapsed,
                        )
                        .padding(horizontal = if (wideTabletStyle) 20.dp else 16.dp, vertical = 8.dp)
                        .testTag("screen-toolbar-expand"),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ShinIcon(
                        imageVector = inputModeIcon,
                        contentDescription = stringResource(ShinStrings.HelperExpand.resourceId),
                        tint = Color(palette.text),
                        size = 16.dp,
                    )
                    Text(
                        text = stringResource(ShinStrings.TerminalToolsAction.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.subheadline.copy(fontWeight = FontWeight.Medium),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        return
    }

    val dockShape = RoundedCornerShape(if (wideTabletStyle) 26.dp else 20.dp)
    val dockPaddingHorizontal = if (wideTabletStyle) 14.dp else 8.dp
    val dockPaddingVertical = if (wideTabletStyle) 10.dp else 8.dp
    val itemSpacing = if (wideTabletStyle) 8.dp else 6.dp
    val openQualitySheetLabel = stringResource(ShinStrings.ScreenToolbarQuality.resourceId)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(dockShape)
            .background(dockBg)
            .border(0.5.dp, Color(palette.hairline), dockShape)
            .padding(horizontal = dockPaddingHorizontal, vertical = dockPaddingVertical)
            .testTag("screen-viewer-toolbar"),
        verticalArrangement = Arrangement.spacedBy(itemSpacing),
    ) {
        // Row 1: [Mode toggle | Quality cycle (long-press opens sheet) | Collapse chevron-down]
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .testTag("screen-toolbar-row-1"),
            horizontalArrangement = Arrangement.spacedBy(itemSpacing),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ToolbarLabeledButton(
                icon = inputModeIcon,
                label = stringResource(inputModeRes.resourceId),
                active = false,
                pillStyle = wideTabletStyle,
                onClick = onToggleInputMode,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-input-mode"),
            )

            ToolbarLabeledButton(
                icon = ShinIcons.Sliders,
                label = stringResource(qualityRes.resourceId),
                active = state.qualityPreset != ScreenQualityPreset.AUTO,
                pillStyle = wideTabletStyle,
                onClick = onCycleQuality,
                onLongClick = onOpenQuality,
                longClickActionLabel = openQualitySheetLabel,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-quality"),
            )

            ToolbarIconButton(
                icon = ShinIcons.ChevronDown,
                contentDescription = stringResource(ShinStrings.HelperCollapse.resourceId),
                active = false,
                destructive = false,
                pillStyle = wideTabletStyle,
                onClick = onToggleCollapsed,
                modifier = Modifier
                    .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp)
                    .testTag("screen-toolbar-collapse"),
            )
        }

        // Row 2: 6 evenly-spaced icon-only buttons [Keyboard | Clipboard | Voice | Fit/Zoom | Host Status | Disconnect]
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .testTag("screen-toolbar-row-2"),
            horizontalArrangement = Arrangement.spacedBy(itemSpacing),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ToolbarIconButton(
                icon = ShinIcons.Keyboard,
                contentDescription = stringResource(ShinStrings.ScreenToolbarKeyboard.resourceId),
                active = state.isKeyboardVisible,
                destructive = false,
                pillStyle = wideTabletStyle,
                onClick = onToggleKeyboard,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-keyboard"),
            )
            ToolbarIconButton(
                icon = ShinIcons.Paste,
                contentDescription = stringResource(ShinStrings.ScreenToolbarClipboard.resourceId),
                active = false,
                destructive = false,
                pillStyle = wideTabletStyle,
                onClick = onSyncClipboard,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-clipboard"),
            )
            ToolbarIconButton(
                icon = ShinIcons.Mic,
                contentDescription = stringResource(ShinStrings.TerminalKeyVoice.resourceId),
                active = false,
                destructive = false,
                pillStyle = wideTabletStyle,
                onClick = onRequestVoice,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-voice"),
            )
            ToolbarIconButton(
                icon = ShinIcons.Maximize,
                contentDescription = stringResource(ShinStrings.ScreenZoomReset.resourceId),
                active = state.zoom > 1.01f,
                destructive = false,
                pillStyle = wideTabletStyle,
                onClick = onResetZoom,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-zoom-reset"),
            )
            ToolbarIconButton(
                icon = ShinIcons.Computer,
                contentDescription = stringResource(ShinStrings.ScreenTitle.resourceId),
                active = false,
                destructive = false,
                pillStyle = wideTabletStyle,
                onClick = onOpenStatus,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-status"),
            )
            ToolbarIconButton(
                icon = ShinIcons.Disconnect,
                contentDescription = stringResource(ShinStrings.ScreenDisconnect.resourceId),
                active = false,
                destructive = true,
                pillStyle = wideTabletStyle,
                onClick = onDisconnect,
                modifier = Modifier
                    .weight(1f)
                    .testTag("screen-toolbar-disconnect"),
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ToolbarLabeledButton(
    icon: ImageVector,
    label: String,
    active: Boolean,
    pillStyle: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    longClickActionLabel: String? = null,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val haptics = LocalHapticFeedback.current
    val shape = if (pillStyle) CircleShape else RoundedCornerShape(12.dp)
    val bgColor = if (active) {
        Color(palette.accent)
    } else {
        Color(if (isDark) palette.pillBackground else palette.raised)
    }
    val fgColor = if (active) Color(palette.onAccent) else Color(palette.text)
    val borderMod = if (active) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), shape)
    val interactionSource = remember { MutableInteractionSource() }

    val clickMod = if (onLongClick != null) {
        Modifier
            .combinedClickable(
                interactionSource = interactionSource,
                indication = NoRippleIndication(fgColor),
                role = Role.Button,
                onClick = onClick,
                onLongClick = {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    onLongClick()
                },
            )
            .semantics {
                if (!longClickActionLabel.isNullOrBlank()) {
                    customActions = listOf(
                        CustomAccessibilityAction(longClickActionLabel) {
                            onLongClick()
                            true
                        },
                    )
                }
            }
    } else {
        Modifier.clickable(
            interactionSource = interactionSource,
            indication = NoRippleIndication(fgColor),
            role = Role.Button,
            onClick = onClick,
        )
    }

    Row(
        modifier = modifier
            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
            .clip(shape)
            .background(bgColor)
            .then(borderMod)
            .pointerHoverIcon(PointerIcon.Hand)
            .then(clickMod)
            .padding(horizontal = if (pillStyle) 16.dp else 12.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ShinIcon(
            imageVector = icon,
            contentDescription = null,
            tint = fgColor,
            size = 16.dp,
        )
        Text(
            text = label,
            color = fgColor,
            style = ShinTheme.typography.subheadline.copy(
                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
            ),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ToolbarIconButton(
    icon: ImageVector,
    contentDescription: String,
    active: Boolean,
    destructive: Boolean,
    pillStyle: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val shape = if (pillStyle) CircleShape else RoundedCornerShape(12.dp)
    val bgColor = when {
        active -> Color(palette.accent)
        destructive -> Color(palette.danger).copy(alpha = if (isDark) 0.14f else 0.08f)
        else -> Color(if (isDark) palette.pillBackground else palette.raised)
    }
    val fgColor = when {
        active -> Color(palette.onAccent)
        destructive -> Color(palette.danger)
        else -> Color(palette.text)
    }
    val borderColor = when {
        active -> Color.Transparent
        destructive -> Color(palette.danger).copy(alpha = 0.28f)
        else -> Color(palette.hairline)
    }

    Box(
        modifier = modifier
            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
            .clip(shape)
            .background(bgColor)
            .then(if (borderColor != Color.Transparent) Modifier.border(0.5.dp, borderColor, shape) else Modifier)
            .pointerHoverIcon(PointerIcon.Hand)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fgColor),
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        ShinIcon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = fgColor,
            size = 18.dp,
        )
    }
}

private fun qualityPresetLabelRes(preset: ScreenQualityPreset): ShinStrings = when (preset) {
    ScreenQualityPreset.AUTO -> ShinStrings.ScreenQualityAuto
    ScreenQualityPreset.SHARP -> ShinStrings.ScreenQualitySharp
    ScreenQualityPreset.BALANCED -> ShinStrings.ScreenQualityBalanced
    ScreenQualityPreset.DATA_SAVER -> ShinStrings.ScreenQualityDataSaver
}

private const val TAP_SLOP_PX = 8f
