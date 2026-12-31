package net.potafree.shinphony.platform.push

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import java.io.File
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.WidgetPulseItem
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import org.json.JSONArray
import org.json.JSONObject

/**
 * Zero-polling Home Widget (`android:updatePeriodMillis="0"`).
 * Redraws only when [ShinphonyPulseWidgetUpdater.update] is triggered by push or session state events,
 * or when the launcher asks [onUpdate] to render a newly added instance from the cached snapshot.
 */
class ShinphonyPulseWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val (snapshot, copy) = ShinphonyPulseWidgetUpdater.restoreIfNeeded(context)
        val views = ShinphonyPulseWidgetUpdater.buildRemoteViews(
            context = context,
            snapshot = snapshot,
            copy = copy,
        )
        for (appWidgetId in appWidgetIds) {
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    override fun onEnabled(context: Context) {
        ShinphonyPulseWidgetUpdater.onWidgetEnabled?.invoke(context)
    }
}

/**
 * Event-driven updater for [ShinphonyPulseWidgetProvider]. Zero polling, zero AlarmManager, zero WorkManager.
 */
object ShinphonyPulseWidgetUpdater {
    private const val WIDGET_TAP_REQUEST_CODE: Int = 4301
    private const val MAX_VISIBLE_ITEMS: Int = 3
    private const val PERSISTED_FILE_NAME: String = "shinphony_pulse_widget_state.json"

    @Volatile
    var lastSnapshot: WidgetPulseSnapshot? = null
        private set

    @Volatile
    var lastCopy: PushDisplayCopy = PushDisplayCopy()
        private set

    @Volatile
    var launchIntentFactory: ((Context) -> Intent)? = null

    @Volatile
    var onWidgetEnabled: ((Context) -> Unit)? = null

    fun update(
        context: Context,
        snapshot: WidgetPulseSnapshot?,
        copy: PushDisplayCopy = PushDisplayCopy(),
    ): Int {
        lastSnapshot = snapshot
        lastCopy = copy
        persistState(context, snapshot, copy)
        val manager = AppWidgetManager.getInstance(context) ?: return 0
        val component = ComponentName(context, ShinphonyPulseWidgetProvider::class.java)
        val ids = manager.getAppWidgetIds(component)
        if (ids.isEmpty()) return 0
        val views = buildRemoteViews(context = context, snapshot = snapshot, copy = copy)
        for (id in ids) {
            manager.updateAppWidget(id, views)
        }
        return ids.size
    }

    internal fun restoreIfNeeded(context: Context): Pair<WidgetPulseSnapshot?, PushDisplayCopy> {
        val current = lastSnapshot
        if (current != null) return current to lastCopy
        val loaded = loadPersistedState(context)
        if (loaded != null) {
            lastSnapshot = loaded.first
            lastCopy = loaded.second
            return loaded
        }
        return null to lastCopy
    }

    private fun stateFile(context: Context): File {
        val dir = context.applicationContext.noBackupFilesDir ?: context.applicationContext.filesDir
        return File(dir, PERSISTED_FILE_NAME)
    }

    private fun persistState(
        context: Context,
        snapshot: WidgetPulseSnapshot?,
        copy: PushDisplayCopy,
    ) {
        runCatching {
            val file = stateFile(context)
            file.parentFile?.mkdirs()
            val root = JSONObject().apply {
                put(
                    "copy",
                    JSONObject().apply {
                        put("widgetTitle", copy.widgetTitle)
                        put("widgetEmpty", copy.widgetEmpty)
                        put("widgetNeedsYouCountFormat", copy.widgetNeedsYouCountFormat)
                        put("widgetWorkingCountFormat", copy.widgetWorkingCountFormat)
                    },
                )
                if (snapshot != null) {
                    val itemsArr = JSONArray()
                    for (item in snapshot.items.take(MAX_VISIBLE_ITEMS)) {
                        itemsArr.put(
                            JSONObject().apply {
                                put("id", item.id)
                                put("hostId", item.hostId)
                                put("lane", item.lane.wireValue)
                                put("title", item.title)
                                put("updatedAtMs", item.updatedAtMs)
                            },
                        )
                    }
                    put(
                        "snapshot",
                        JSONObject().apply {
                            put("updatedAtMs", snapshot.updatedAtMs)
                            put("privateMode", snapshot.privateMode)
                            put("previewMode", snapshot.previewMode.rawValue)
                            put("needsYouCount", snapshot.needsYouCount)
                            put("workingCount", snapshot.workingCount)
                            put("failedCount", snapshot.failedCount)
                            put("completedCount", snapshot.completedCount)
                            put("items", itemsArr)
                        },
                    )
                }
            }
            val tmp = File(file.parentFile, "$PERSISTED_FILE_NAME.tmp")
            tmp.writeText(root.toString(), Charsets.UTF_8)
            if (!tmp.renameTo(file)) {
                file.writeText(root.toString(), Charsets.UTF_8)
                tmp.delete()
            }
        }
    }

    private fun loadPersistedState(context: Context): Pair<WidgetPulseSnapshot?, PushDisplayCopy>? {
        return runCatching {
            val file = stateFile(context)
            if (!file.isFile) return null
            val root = JSONObject(file.readText(Charsets.UTF_8))
            val copyObj = root.optJSONObject("copy")
            val copy = if (copyObj != null) {
                PushDisplayCopy(
                    widgetTitle = copyObj.optString("widgetTitle", PushDisplayCopy().widgetTitle),
                    widgetEmpty = copyObj.optString("widgetEmpty", PushDisplayCopy().widgetEmpty),
                    widgetNeedsYouCountFormat = copyObj.optString(
                        "widgetNeedsYouCountFormat",
                        PushDisplayCopy().widgetNeedsYouCountFormat,
                    ),
                    widgetWorkingCountFormat = copyObj.optString(
                        "widgetWorkingCountFormat",
                        PushDisplayCopy().widgetWorkingCountFormat,
                    ),
                )
            } else {
                PushDisplayCopy()
            }
            val snapObj = root.optJSONObject("snapshot")
            val snapshot = if (snapObj != null) {
                val itemsJson = snapObj.optJSONArray("items")
                val items = buildList {
                    if (itemsJson != null) {
                        for (i in 0 until itemsJson.length()) {
                            val obj = itemsJson.optJSONObject(i) ?: continue
                            add(
                                WidgetPulseItem(
                                    id = obj.optString("id"),
                                    hostId = obj.optString("hostId"),
                                    lane = PushLane.fromCategoryOrStatus(null, obj.optString("lane")),
                                    agent = null,
                                    title = obj.optString("title"),
                                    project = null,
                                    updatedAtMs = obj.optLong("updatedAtMs"),
                                ),
                            )
                        }
                    }
                }
                val isPrivate = snapObj.optBoolean("privateMode", false)
                val restoredPreview = snapObj.optString("previewMode", "").takeIf { it.isNotBlank() }?.let { raw ->
                    NotificationPreviewMode.entries.firstOrNull { it.rawValue == raw }
                } ?: if (isPrivate) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL
                WidgetPulseSnapshot(
                    updatedAtMs = snapObj.optLong("updatedAtMs"),
                    privateMode = isPrivate,
                    needsYouCount = snapObj.optInt("needsYouCount", 0),
                    workingCount = snapObj.optInt("workingCount", 0),
                    failedCount = snapObj.optInt("failedCount", 0),
                    completedCount = snapObj.optInt("completedCount", 0),
                    hosts = emptyList(),
                    items = items,
                    previewMode = restoredPreview,
                )
            } else {
                null
            }
            snapshot to copy
        }.getOrNull()
    }

    fun buildRemoteViews(
        context: Context,
        snapshot: WidgetPulseSnapshot?,
        copy: PushDisplayCopy = PushDisplayCopy(),
    ): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_shinphony_pulse)
        views.setTextViewText(R.id.widget_pulse_title, copy.widgetTitle)

        val needsYouCount = snapshot?.needsYouCount ?: 0
        if (needsYouCount > 0) {
            views.setViewVisibility(R.id.widget_pulse_needs_you_badge, View.VISIBLE)
            views.setTextViewText(R.id.widget_pulse_needs_you_badge, copy.formatWidgetNeedsYouCount(needsYouCount))
        } else {
            views.setViewVisibility(R.id.widget_pulse_needs_you_badge, View.GONE)
        }

        val workingCount = snapshot?.workingCount ?: 0
        if (workingCount > 0) {
            views.setViewVisibility(R.id.widget_pulse_working_count, View.VISIBLE)
            views.setTextViewText(R.id.widget_pulse_working_count, copy.formatWidgetWorkingCount(workingCount))
        } else {
            views.setViewVisibility(R.id.widget_pulse_working_count, View.GONE)
        }

        val itemIds = intArrayOf(
            R.id.widget_pulse_item_1,
            R.id.widget_pulse_item_2,
            R.id.widget_pulse_item_3,
        )
        val visibleItems = if (snapshot == null || snapshot.privateMode) {
            emptyList()
        } else {
            snapshot.items.take(MAX_VISIBLE_ITEMS)
        }

        if (visibleItems.isEmpty()) {
            views.setViewVisibility(R.id.widget_pulse_empty, View.VISIBLE)
            views.setTextViewText(R.id.widget_pulse_empty, copy.widgetEmpty)
            for (viewId in itemIds) {
                views.setViewVisibility(viewId, View.GONE)
            }
        } else {
            views.setViewVisibility(R.id.widget_pulse_empty, View.GONE)
            for (i in itemIds.indices) {
                val item = visibleItems.getOrNull(i)
                if (item != null) {
                    views.setViewVisibility(itemIds[i], View.VISIBLE)
                    views.setTextViewText(itemIds[i], item.title)
                } else {
                    views.setViewVisibility(itemIds[i], View.GONE)
                }
            }
        }

        val launchIntent = launchIntentFactory?.invoke(context) ?: PushIntents.buildLaunchIntent(context)
        val tapPendingIntent = PendingIntent.getActivity(
            context,
            WIDGET_TAP_REQUEST_CODE,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        views.setOnClickPendingIntent(R.id.widget_pulse_root, tapPendingIntent)
        return views
    }

    internal fun clearInMemoryCacheForTesting() {
        lastSnapshot = null
        lastCopy = PushDisplayCopy()
    }

    internal fun resetForTesting(context: Context? = null) {
        lastSnapshot = null
        lastCopy = PushDisplayCopy()
        launchIntentFactory = null
        onWidgetEnabled = null
        if (context != null) {
            runCatching { stateFile(context).delete() }
        }
    }
}
