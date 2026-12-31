package net.potafree.shinphony.feature.terminal.input

import android.content.Context
import android.graphics.Matrix
import android.os.Looper
import android.text.InputType
import android.util.AttributeSet
import android.view.GestureDetector
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.PointerIcon
import android.view.View
import android.view.inputmethod.CursorAnchorInfo
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import androidx.core.view.ViewCompat
import net.potafree.shinphony.core.models.terminal.ModifierLock
import net.potafree.shinphony.core.models.terminal.MouseAction
import net.potafree.shinphony.core.models.terminal.MouseButton
import net.potafree.shinphony.core.models.terminal.MouseReporter
import net.potafree.shinphony.core.models.terminal.MouseTracking
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.core.models.terminal.TerminalCustomActionKind
import net.potafree.shinphony.core.models.terminal.TerminalKeyEncoder
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.feature.terminal.accessibility.TerminalOutputAnnouncer
import net.potafree.shinphony.feature.terminal.accessibility.TerminalRowAccessibilityDelegate
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge

class TerminalInputView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {

    var inputMode: InputMode = InputMode.COMPOSING
        set(value) {
            if (field == value) return
            field = value
            activeConnection?.finishComposingText()
            restartInputHandler()
        }
    var modifierLock: ModifierLock = ModifierLock()
        private set
    var onComposingChanged: (String) -> Unit = {}
    var onModifierStateChanged: () -> Unit = {}
    var onPasteRequested: (PendingPasteConfirmation) -> Unit = {}
    var onSecondaryClick: ((Float, Float) -> Unit)? = null
    internal var showSoftInputHandler: () -> Boolean = {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        if (imm == null) {
            false
        } else {
            val shown = imm.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
            if (!shown) {
                post {
                    if (isAttachedToWindow && hasFocus()) {
                        imm.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
                    }
                }
            }
            shown
        }
    }
    internal var restartInputHandler: () -> Unit = {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.restartInput(this)
    }

    private var bridge: TerminalHostBridge? = null
    private var activeConnection: TerminalInputConnection? = null
    private var gestureController: TerminalGestureController? = null
    private var isDraggingSelection: Boolean = false
    private var secondaryClickHandledOnDown: Boolean = false
    private var secondaryClickReportedToPty: Boolean = false
    private var secondaryClickHandledInGeneric: Boolean = false
    private val locationOnScreen = IntArray(2)
    private val anchorMatrix = Matrix()

    val rowAccessibilityDelegate: TerminalRowAccessibilityDelegate = TerminalRowAccessibilityDelegate(
        hostView = this,
        bridgeProvider = { bridge },
    )
    val outputAnnouncer: TerminalOutputAnnouncer = TerminalOutputAnnouncer(
        isAccessibilityActive = { rowAccessibilityDelegate.isActive() },
    )

    private val gestureDetector = GestureDetector(
        context,
        object : GestureDetector.SimpleOnGestureListener() {
            override fun onDown(e: MotionEvent): Boolean = true

            override fun onScroll(
                e1: MotionEvent?,
                e2: MotionEvent,
                distanceX: Float,
                distanceY: Float,
            ): Boolean {
                val controller = gestureController ?: return false
                controller.onVerticalScroll(distanceY, e2.x, e2.y)
                return true
            }

            override fun onFling(
                e1: MotionEvent?,
                e2: MotionEvent,
                velocityX: Float,
                velocityY: Float,
            ): Boolean {
                val controller = gestureController ?: return false
                controller.onVerticalFling(-velocityY, e2.x, e2.y)
                return true
            }

            override fun onLongPress(e: MotionEvent) {
                val controller = gestureController ?: return
                isDraggingSelection = true
                controller.onLongPress(e.x, e.y)
            }

            override fun onSingleTapUp(e: MotionEvent): Boolean {
                val controller = gestureController
                if (controller != null && controller.onSingleTap(e.x, e.y)) {
                    return true
                }
                requestFocus()
                showSoftInputHandler()
                return true
            }
        },
    )

    init {
        isFocusable = true
        isFocusableInTouchMode = true
        ViewCompat.setAccessibilityDelegate(this, rowAccessibilityDelegate)
    }

    fun announceOutput(text: String, nowMs: Long = System.currentTimeMillis()) {
        val message = outputAnnouncer.noteOutput(text, nowMs) ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            @Suppress("DEPRECATION")
            announceForAccessibility(message)
        } else {
            post {
                if (isAttachedToWindow) {
                    @Suppress("DEPRECATION")
                    announceForAccessibility(message)
                }
            }
        }
    }

    fun noteKeystroke(nowMs: Long = System.currentTimeMillis()) {
        outputAnnouncer.noteKeystroke(nowMs)
    }

    fun syncSelection(range: TerminalSelectionRange?) {
        gestureController?.syncSelection(range)
    }

    override fun dispatchHoverEvent(event: MotionEvent): Boolean {
        if (rowAccessibilityDelegate.dispatchHoverEvent(event)) {
            return true
        }
        return super.dispatchHoverEvent(event)
    }

    fun bindBridge(
        hostBridge: TerminalHostBridge,
        gestures: TerminalGestureController? = null,
        sharedModifierLock: ModifierLock = modifierLock,
    ) {
        bridge = hostBridge
        gestureController = gestures
        modifierLock = sharedModifierLock
        activeConnection = null
    }

    override fun onCheckIsTextEditor(): Boolean = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        val hostBridge = bridge ?: return null
        outAttrs.inputType = when (inputMode) {
            InputMode.COMPOSING -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            InputMode.DIRECT -> InputType.TYPE_CLASS_TEXT or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
                InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
        }
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or
            EditorInfo.IME_FLAG_NO_FULLSCREEN or
            EditorInfo.IME_ACTION_NONE
        val connection = TerminalInputConnection(
            targetView = this,
            bridge = hostBridge,
            modifierLock = modifierLock,
            inputModeProvider = { inputMode },
            onComposingChanged = onComposingChanged,
            onModifierStateChanged = onModifierStateChanged,
            onPasteRequested = onPasteRequested,
            onCursorAnchorUpdate = { updateCursorAnchorInfo() },
            onInputDispatched = { outputAnnouncer.noteKeystroke(System.currentTimeMillis()) },
        )
        activeConnection = connection
        return connection
    }

    fun updateCursorAnchorInfo() {
        val hostBridge = bridge ?: return
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager ?: return
        val metrics = hostBridge.cursorMetrics()
        getLocationOnScreen(locationOnScreen)
        anchorMatrix.reset()
        anchorMatrix.setTranslate(locationOnScreen[0].toFloat(), locationOnScreen[1].toFloat())
        val composing = activeConnection?.currentComposingText().orEmpty()
        val builder = CursorAnchorInfo.Builder()
            .setMatrix(anchorMatrix)
            .setSelectionRange(composing.length, composing.length)
            .setInsertionMarkerLocation(
                metrics.xPx,
                metrics.yPx,
                metrics.yPx + metrics.cellHeightPx,
                metrics.yPx + metrics.cellHeightPx,
                CursorAnchorInfo.FLAG_HAS_VISIBLE_REGION,
            )
        if (composing.isNotEmpty()) {
            builder.setComposingText(0, composing)
        }
        imm.updateCursorAnchorInfo(this, builder.build())
    }

    fun requestPaste(text: String) {
        ensureConnection()?.requestPaste(text)
    }

    fun confirmPaste(text: String) {
        ensureConnection()?.confirmPaste(text)
    }

    fun sendKeyBarAction(action: TerminalAccessoryAction, tmuxPrefix: String? = null) {
        val hostBridge = bridge ?: return
        val hadHeld = !modifierLock.isEmpty
        val held = modifierLock.consume()
        if (hadHeld) {
            onModifierStateChanged()
        }
        val seq = TerminalKeyEncoder.encodeKeyBarAction(
            action = action,
            held = held,
            tmuxPrefix = tmuxPrefix,
            applicationCursor = hostBridge.currentModes().applicationCursor,
        )
        if (seq.isNotEmpty()) {
            outputAnnouncer.noteKeystroke(System.currentTimeMillis())
            hostBridge.sendInput(seq.toByteArray(Charsets.UTF_8))
        }
    }

    fun sendCustomAction(action: TerminalCustomAction) {
        val hostBridge = bridge ?: return
        if (action.kind == TerminalCustomActionKind.PASTE) return
        val text = action.inputText
        if (text.isNotEmpty()) {
            outputAnnouncer.noteKeystroke(System.currentTimeMillis())
            hostBridge.sendInput(text.toByteArray(Charsets.UTF_8))
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (event != null && ensureConnection()?.handleKeyEvent(event) == true) {
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onResolvePointerIcon(event: MotionEvent?, pointerIndex: Int): PointerIcon =
        PointerIcon.getSystemIcon(context, PointerIcon.TYPE_TEXT)

    override fun onGenericMotionEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_SCROLL -> {
                val vScroll = event.getAxisValue(MotionEvent.AXIS_VSCROLL)
                if (vScroll != 0f) {
                    val cellHeight = bridge?.cursorMetrics()?.cellHeightPx?.coerceAtLeast(1f)
                        ?: DEFAULT_SCROLL_CELL_HEIGHT_PX
                    gestureController?.onVerticalScroll(
                        deltaYPx = vScroll * cellHeight * MOUSE_WHEEL_LINES_PER_TICK,
                        focusXPx = event.x,
                        focusYPx = event.y,
                    )
                    return true
                }
            }
            MotionEvent.ACTION_HOVER_MOVE -> {
                val hostBridge = bridge
                if (hostBridge != null && hostBridge.currentModes().mouseMode.tracking == MouseTracking.ANY) {
                    val modes = hostBridge.currentModes()
                    val cell = hostBridge.cellAtPoint(event.x, event.y)
                    if (cell != null) {
                        val bytes = MouseReporter.encodeSgrBytes(
                            button = MouseButton.NONE,
                            action = MouseAction.MOTION,
                            col = cell.col + 1,
                            row = cell.row + 1,
                            maxCols = modes.cols,
                            maxRows = modes.rows,
                        )
                        hostBridge.sendInput(bytes)
                    }
                }
                return true
            }
            MotionEvent.ACTION_BUTTON_PRESS -> {
                if (event.actionButton == MotionEvent.BUTTON_SECONDARY) {
                    if (!secondaryClickHandledOnDown) {
                        secondaryClickHandledInGeneric = true
                        secondaryClickReportedToPty = handleSecondaryButtonPress(event.x, event.y)
                    }
                    return true
                }
            }
            MotionEvent.ACTION_BUTTON_RELEASE -> {
                if (event.actionButton == MotionEvent.BUTTON_SECONDARY) {
                    if (secondaryClickHandledInGeneric) {
                        secondaryClickHandledInGeneric = false
                        if (secondaryClickReportedToPty) {
                            secondaryClickReportedToPty = false
                            reportSecondaryButtonRelease(event.x, event.y)
                        }
                    }
                    return true
                }
            }
        }
        return super.onGenericMotionEvent(event)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN &&
            (event.buttonState and MotionEvent.BUTTON_SECONDARY) != 0
        ) {
            secondaryClickHandledOnDown = true
            secondaryClickReportedToPty = handleSecondaryButtonPress(event.x, event.y)
            return true
        }
        if (secondaryClickHandledOnDown) {
            when (event.actionMasked) {
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    secondaryClickHandledOnDown = false
                    if (secondaryClickReportedToPty) {
                        secondaryClickReportedToPty = false
                        if (event.actionMasked == MotionEvent.ACTION_UP) {
                            reportSecondaryButtonRelease(event.x, event.y)
                        }
                    }
                    return true
                }
                MotionEvent.ACTION_MOVE -> return true
            }
        }
        if (isDraggingSelection) {
            when (event.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    gestureController?.onSelectionDrag(event.x, event.y)
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    isDraggingSelection = false
                    gestureController?.onSelectionDragEnd()
                    return true
                }
            }
        }
        return gestureDetector.onTouchEvent(event) || super.onTouchEvent(event)
    }

    private fun handleSecondaryButtonPress(xPx: Float, yPx: Float): Boolean {
        val hostBridge = bridge
        val modes = hostBridge?.currentModes()
        val tracking = modes?.mouseMode?.tracking ?: MouseTracking.NONE
        if (hostBridge != null && modes != null && tracking != MouseTracking.NONE) {
            val cell = hostBridge.cellAtPoint(xPx, yPx)
            val bytes = MouseReporter.encodeSgrBytes(
                button = MouseButton.RIGHT,
                action = MouseAction.PRESS,
                col = (cell?.col ?: 0) + 1,
                row = (cell?.row ?: 0) + 1,
                maxCols = modes.cols,
                maxRows = modes.rows,
            )
            hostBridge.sendInput(bytes)
            return true
        }
        onSecondaryClick?.invoke(xPx, yPx)
        return false
    }

    private fun reportSecondaryButtonRelease(xPx: Float, yPx: Float) {
        val hostBridge = bridge ?: return
        val modes = hostBridge.currentModes()
        val tracking = modes.mouseMode.tracking
        if (tracking == MouseTracking.NONE || tracking == MouseTracking.X10) return
        val cell = hostBridge.cellAtPoint(xPx, yPx)
        val bytes = MouseReporter.encodeSgrBytes(
            button = MouseButton.RIGHT,
            action = MouseAction.RELEASE,
            col = (cell?.col ?: 0) + 1,
            row = (cell?.row ?: 0) + 1,
            maxCols = modes.cols,
            maxRows = modes.rows,
        )
        hostBridge.sendInput(bytes)
    }

    companion object {
        private const val MOUSE_WHEEL_LINES_PER_TICK: Float = 3f
        private const val DEFAULT_SCROLL_CELL_HEIGHT_PX: Float = 36f
    }

    private fun ensureConnection(): TerminalInputConnection? {
        activeConnection?.let { return it }
        val hostBridge = bridge ?: return null
        return TerminalInputConnection(
            targetView = this,
            bridge = hostBridge,
            modifierLock = modifierLock,
            inputModeProvider = { inputMode },
            onComposingChanged = onComposingChanged,
            onModifierStateChanged = onModifierStateChanged,
            onPasteRequested = onPasteRequested,
            onCursorAnchorUpdate = { updateCursorAnchorInfo() },
            onInputDispatched = { outputAnnouncer.noteKeystroke(System.currentTimeMillis()) },
        ).also { activeConnection = it }
    }
}
