package net.potafree.shinphony.feature.terminal.accessibility

import android.content.Context
import android.graphics.Rect
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import androidx.core.view.AccessibilityDelegateCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import androidx.core.view.accessibility.AccessibilityNodeProviderCompat
import kotlin.math.roundToInt
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Lazy TalkBack row accessibility delegate for [net.potafree.shinphony.feature.terminal.input.TerminalInputView].
 * Allocates zero virtual nodes and reads zero terminal rows while accessibility/touch exploration is off.
 */
class TerminalRowAccessibilityDelegate(
    private val hostView: View,
    private val bridgeProvider: () -> TerminalHostBridge?,
    private val isAccessibilityActive: () -> Boolean = { isTouchExplorationEnabled(hostView.context) },
) : AccessibilityDelegateCompat() {

    var virtualNodeBuildCount: Int = 0
        private set

    private var cachedProvider: AccessibilityNodeProviderCompat? = null
    private var hoveredVirtualId: Int = INVALID_VIRTUAL_ID
    private val screenLocation = IntArray(2)

    fun isActive(): Boolean = isAccessibilityActive()

    override fun getAccessibilityNodeProvider(host: View): AccessibilityNodeProviderCompat? {
        if (!isAccessibilityActive()) return null
        cachedProvider?.let { return it }
        return object : AccessibilityNodeProviderCompat() {
            override fun createAccessibilityNodeInfo(virtualViewId: Int): AccessibilityNodeInfoCompat? {
                if (!isAccessibilityActive()) return null
                return when (virtualViewId) {
                    HOST_VIEW_ID -> buildHostNode()
                    CURSOR_VIRTUAL_ID -> buildCursorNode()
                    else -> buildRowNode(virtualViewId)
                }
            }
        }.also { cachedProvider = it }
    }

    fun virtualViewIdAt(xPx: Float, yPx: Float): Int {
        if (!isAccessibilityActive()) return INVALID_VIRTUAL_ID
        val bridge = bridgeProvider() ?: return INVALID_VIRTUAL_ID
        val rowCount = bridge.visibleRowCount()
        if (rowCount <= 0) return INVALID_VIRTUAL_ID
        val cellHeight = bridge.cursorMetrics().cellHeightPx.coerceAtLeast(1f)
        val row = (yPx / cellHeight).toInt()
        return if (row in 0 until rowCount) row else INVALID_VIRTUAL_ID
    }

    fun dispatchHoverEvent(event: MotionEvent): Boolean {
        if (!isAccessibilityActive()) return false
        return when (event.actionMasked) {
            MotionEvent.ACTION_HOVER_ENTER,
            MotionEvent.ACTION_HOVER_MOVE,
            -> {
                val targetId = virtualViewIdAt(event.x, event.y)
                updateHoveredVirtualView(targetId)
                targetId != INVALID_VIRTUAL_ID
            }
            MotionEvent.ACTION_HOVER_EXIT -> {
                if (hoveredVirtualId != INVALID_VIRTUAL_ID) {
                    updateHoveredVirtualView(INVALID_VIRTUAL_ID)
                    true
                } else {
                    false
                }
            }
            else -> false
        }
    }

    private fun updateHoveredVirtualView(nextId: Int) {
        if (hoveredVirtualId == nextId) return
        val previous = hoveredVirtualId
        hoveredVirtualId = nextId
        if (nextId != INVALID_VIRTUAL_ID) {
            sendVirtualEvent(nextId, AccessibilityEvent.TYPE_VIEW_HOVER_ENTER)
        }
        if (previous != INVALID_VIRTUAL_ID) {
            sendVirtualEvent(previous, AccessibilityEvent.TYPE_VIEW_HOVER_EXIT)
        }
    }

    private fun sendVirtualEvent(virtualId: Int, eventType: Int) {
        val parent = hostView.parent ?: return
        val event = AccessibilityEvent.obtain(eventType)
        event.packageName = hostView.context.packageName
        event.className = TEXT_VIEW_CLASS
        event.setSource(hostView, virtualId)
        parent.requestSendAccessibilityEvent(hostView, event)
    }

    private fun buildHostNode(): AccessibilityNodeInfoCompat {
        val node = AccessibilityNodeInfoCompat.obtain(hostView)
        super.onInitializeAccessibilityNodeInfo(hostView, node)
        val bridge = bridgeProvider() ?: return node
        val rowCount = bridge.visibleRowCount().coerceAtLeast(0)
        for (row in 0 until rowCount) {
            node.addChild(hostView, row)
        }
        if (bridge.cursorCell() != null) {
            node.addChild(hostView, CURSOR_VIRTUAL_ID)
        }
        return node
    }

    private fun buildRowNode(row: Int): AccessibilityNodeInfoCompat? {
        val bridge = bridgeProvider() ?: return null
        val rowCount = bridge.visibleRowCount()
        if (row !in 0 until rowCount) return null

        virtualNodeBuildCount++
        val raw = bridge.visibleRowText(row).orEmpty().trimEnd(' ')
        val label = hostView.context.getString(ShinStrings.TerminalA11yRow.resourceId, row + 1, raw)

        val metrics = bridge.cursorMetrics()
        val cols = bridge.currentModes().cols.coerceAtLeast(1)
        val cellHeight = metrics.cellHeightPx.coerceAtLeast(1f)
        val rowWidth = (cols * metrics.cellWidthPx.coerceAtLeast(1f)).roundToInt()
        val top = (row * cellHeight).roundToInt()
        val bottom = ((row + 1) * cellHeight).roundToInt()

        val parentRect = Rect(0, top, rowWidth, bottom)
        hostView.getLocationOnScreen(screenLocation)
        val screenRect = Rect(
            parentRect.left + screenLocation[0],
            parentRect.top + screenLocation[1],
            parentRect.right + screenLocation[0],
            parentRect.bottom + screenLocation[1],
        )

        return AccessibilityNodeInfoCompat.obtain().apply {
            packageName = hostView.context.packageName
            className = TEXT_VIEW_CLASS
            contentDescription = label
            setParent(hostView)
            setSource(hostView, row)
            @Suppress("DEPRECATION")
            setBoundsInParent(parentRect)
            setBoundsInScreen(screenRect)
            isFocusable = true
            isVisibleToUser = true
            isScreenReaderFocusable = true
        }
    }

    private fun buildCursorNode(): AccessibilityNodeInfoCompat? {
        val bridge = bridgeProvider() ?: return null
        val cursor = bridge.cursorCell() ?: return null

        virtualNodeBuildCount++
        val label = hostView.context.getString(
            ShinStrings.TerminalA11yCursor.resourceId,
            cursor.row + 1,
            cursor.col + 1,
        )
        val metrics = bridge.cursorMetrics()
        val cellWidth = metrics.cellWidthPx.coerceAtLeast(1f)
        val cellHeight = metrics.cellHeightPx.coerceAtLeast(1f)
        val left = (cursor.col * cellWidth).roundToInt()
        val top = (cursor.row * cellHeight).roundToInt()
        val right = ((cursor.col + 1) * cellWidth).roundToInt()
        val bottom = ((cursor.row + 1) * cellHeight).roundToInt()

        val parentRect = Rect(left, top, right, bottom)
        hostView.getLocationOnScreen(screenLocation)
        val screenRect = Rect(
            parentRect.left + screenLocation[0],
            parentRect.top + screenLocation[1],
            parentRect.right + screenLocation[0],
            parentRect.bottom + screenLocation[1],
        )

        return AccessibilityNodeInfoCompat.obtain().apply {
            packageName = hostView.context.packageName
            className = TEXT_VIEW_CLASS
            contentDescription = label
            setParent(hostView)
            setSource(hostView, CURSOR_VIRTUAL_ID)
            @Suppress("DEPRECATION")
            setBoundsInParent(parentRect)
            setBoundsInScreen(screenRect)
            isFocusable = true
            isVisibleToUser = true
            isScreenReaderFocusable = true
        }
    }

    companion object {
        const val HOST_VIEW_ID: Int = AccessibilityNodeProviderCompat.HOST_VIEW_ID
        const val CURSOR_VIRTUAL_ID: Int = Int.MAX_VALUE - 1
        const val INVALID_VIRTUAL_ID: Int = Int.MIN_VALUE
        private const val TEXT_VIEW_CLASS: String = "android.widget.TextView"

        fun isTouchExplorationEnabled(context: Context): Boolean {
            val manager = context.getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager
                ?: return false
            return manager.isEnabled && manager.isTouchExplorationEnabled
        }
    }
}

/**
 * Throttled live-output announcer for TalkBack (1:1 port of iOS TerminalOutputAnnouncer):
 * - Silent with zero work when accessibility is off.
 * - Drops user keystroke echo arriving within [ECHO_WINDOW_MS] (300 ms).
 * - Coalesces output at most once per [MINIMUM_INTERVAL_MS] (1000 ms), keeping the newest
 *   [MAXIMUM_CHARACTERS] (200) characters.
 */
class TerminalOutputAnnouncer(
    var isAccessibilityActive: () -> Boolean,
) {
    private val lock = Any()

    var announcementCount: Int = 0
        get() = synchronized(lock) { field }
        private set

    private val buffered = mutableListOf<String>()
    private var lastAnnouncementAtMs: Long? = null
    private var lastKeystrokeAtMs: Long? = null

    val hasBufferedOutput: Boolean
        get() = synchronized(lock) { buffered.isNotEmpty() }

    fun noteKeystroke(atMs: Long) {
        synchronized(lock) {
            lastKeystrokeAtMs = atMs
        }
    }

    fun noteOutput(text: String, atMs: Long): String? = synchronized(lock) {
        if (!isAccessibilityActive()) return@synchronized null
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return@synchronized null
        val keystrokeAt = lastKeystrokeAtMs
        if (keystrokeAt != null && (atMs - keystrokeAt) <= ECHO_WINDOW_MS) {
            return@synchronized null
        }
        buffered.add(trimmed)
        announceIfDueLocked(atMs)
    }

    fun flush(atMs: Long): String? = synchronized(lock) {
        if (!isAccessibilityActive() || buffered.isEmpty()) return@synchronized null
        announceIfDueLocked(atMs)
    }

    private fun announceIfDueLocked(atMs: Long): String? {
        val lastAt = lastAnnouncementAtMs
        if (lastAt != null && (atMs - lastAt) < MINIMUM_INTERVAL_MS) {
            return null
        }
        val coalesced = buffered.joinToString("\n")
        buffered.clear()
        lastAnnouncementAtMs = atMs
        announcementCount++
        return coalesced.takeLast(MAXIMUM_CHARACTERS)
    }

    companion object {
        const val MINIMUM_INTERVAL_MS: Long = 1_000L
        const val MAXIMUM_CHARACTERS: Int = 200
        const val ECHO_WINDOW_MS: Long = 300L
    }
}
