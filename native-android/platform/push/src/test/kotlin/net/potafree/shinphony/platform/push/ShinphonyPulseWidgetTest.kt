package net.potafree.shinphony.platform.push

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.WidgetPulseItem
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ShinphonyPulseWidgetTest {

    private lateinit var context: Context
    private lateinit var appWidgetManager: AppWidgetManager

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        appWidgetManager = AppWidgetManager.getInstance(context)
        ShinphonyPulseWidgetUpdater.resetForTesting(context)
    }

    @After
    fun tearDown() {
        ShinphonyPulseWidgetUpdater.resetForTesting(context)
    }

    private fun sampleSnapshot(
        needsYou: Int = 2,
        working: Int = 3,
        privateMode: Boolean = false,
        titles: List<String> = listOf("Alpha", "Beta", "Gamma", "Delta"),
    ): WidgetPulseSnapshot = WidgetPulseSnapshot(
        updatedAtMs = 1_700_000_000_000L,
        privateMode = privateMode,
        needsYouCount = needsYou,
        workingCount = working,
        failedCount = 0,
        completedCount = 0,
        hosts = emptyList(),
        items = if (privateMode) {
            emptyList()
        } else {
            titles.mapIndexed { idx, title ->
                WidgetPulseItem(
                    id = "item-$idx",
                    hostId = "srv-1",
                    lane = if (idx < needsYou) PushLane.NEEDS_YOU else PushLane.WORKING,
                    agent = "claude",
                    title = title,
                    project = "shinphony",
                    updatedAtMs = 1_700_000_000_000L - idx,
                )
            }
        },
    )

    @Test
    fun widgetInfoXmlDeclaresZeroUpdatePeriodMillis() {
        val parser = context.resources.getXml(R.xml.shinphony_pulse_widget_info)
        var foundTag = false
        var updatePeriod: String? = null
        var event = parser.eventType
        while (event != org.xmlpull.v1.XmlPullParser.END_DOCUMENT) {
            if (event == org.xmlpull.v1.XmlPullParser.START_TAG && parser.name == "appwidget-provider") {
                foundTag = true
                updatePeriod = parser.getAttributeValue(
                    "http://schemas.android.com/apk/res/android",
                    "updatePeriodMillis",
                )
                break
            }
            event = parser.next()
        }
        assertEquals(true, foundTag)
        assertEquals("0", updatePeriod)
    }

    @Test
    fun buildRemoteViewsDisplaysCountsAndAtMostThreeSessions() {
        val copy = PushDisplayCopy(
            widgetTitle = "Session pulse",
            widgetEmpty = "All quiet",
            widgetNeedsYouCountFormat = "%1\$d waiting",
            widgetWorkingCountFormat = "%1\$d working",
        )
        val views = ShinphonyPulseWidgetUpdater.buildRemoteViews(
            context = context,
            snapshot = sampleSnapshot(),
            copy = copy,
        )
        val applied = views.apply(context, FrameLayout(context))

        assertEquals("Session pulse", applied.findViewById<TextView>(R.id.widget_pulse_title).text.toString())
        val badge = applied.findViewById<TextView>(R.id.widget_pulse_needs_you_badge)
        assertEquals(View.VISIBLE, badge.visibility)
        assertEquals("2 waiting", badge.text.toString())

        val working = applied.findViewById<TextView>(R.id.widget_pulse_working_count)
        assertEquals(View.VISIBLE, working.visibility)
        assertEquals("3 working", working.text.toString())

        assertEquals(View.GONE, applied.findViewById<TextView>(R.id.widget_pulse_empty).visibility)
        assertEquals("Alpha", applied.findViewById<TextView>(R.id.widget_pulse_item_1).text.toString())
        assertEquals("Beta", applied.findViewById<TextView>(R.id.widget_pulse_item_2).text.toString())
        assertEquals("Gamma", applied.findViewById<TextView>(R.id.widget_pulse_item_3).text.toString())
    }

    @Test
    fun emptyOrPrivateSnapshotShowsEmptyCopyAndHidesZeroBadges() {
        val copy = PushDisplayCopy(
            widgetTitle = "Session pulse",
            widgetEmpty = "All quiet",
        )
        val views = ShinphonyPulseWidgetUpdater.buildRemoteViews(
            context = context,
            snapshot = sampleSnapshot(needsYou = 0, working = 0, titles = emptyList()),
            copy = copy,
        )
        val applied = views.apply(context, FrameLayout(context))

        assertEquals(View.GONE, applied.findViewById<TextView>(R.id.widget_pulse_needs_you_badge).visibility)
        assertEquals(View.GONE, applied.findViewById<TextView>(R.id.widget_pulse_working_count).visibility)
        assertEquals(View.VISIBLE, applied.findViewById<TextView>(R.id.widget_pulse_empty).visibility)
        assertEquals("All quiet", applied.findViewById<TextView>(R.id.widget_pulse_empty).text.toString())
        assertEquals(View.GONE, applied.findViewById<TextView>(R.id.widget_pulse_item_1).visibility)
        assertEquals(View.GONE, applied.findViewById<TextView>(R.id.widget_pulse_item_2).visibility)
        assertEquals(View.GONE, applied.findViewById<TextView>(R.id.widget_pulse_item_3).visibility)
    }

    @Test
    fun updatePushesToAllWidgetInstancesAndProviderOnUpdateUsesCachedSnapshot() {
        val shadowManager = shadowOf(appWidgetManager)
        val widgetId = shadowManager.createWidget(
            ShinphonyPulseWidgetProvider::class.java,
            R.layout.widget_shinphony_pulse,
        )
        assertEquals(1, appWidgetManager.getAppWidgetIds(ComponentName(context, ShinphonyPulseWidgetProvider::class.java)).size)

        val updatedCount = ShinphonyPulseWidgetUpdater.update(
            context = context,
            snapshot = sampleSnapshot(needsYou = 1, working = 1, titles = listOf("Deploy")),
            copy = PushDisplayCopy(),
        )
        assertEquals(1, updatedCount)
        assertNotNull(ShinphonyPulseWidgetUpdater.lastSnapshot)

        val rendered = shadowManager.getViewFor(widgetId)
        assertEquals("Deploy", rendered.findViewById<TextView>(R.id.widget_pulse_item_1).text.toString())

        val provider = ShinphonyPulseWidgetProvider()
        provider.onUpdate(context, appWidgetManager, intArrayOf(widgetId))
        val reRendered = shadowManager.getViewFor(widgetId)
        assertEquals("Deploy", reRendered.findViewById<TextView>(R.id.widget_pulse_item_1).text.toString())
    }

    @Test
    fun persistedWidgetSnapshotRestoresLocalizedStateAcrossProcessRestart() {
        val shadowManager = shadowOf(appWidgetManager)
        val widgetId = shadowManager.createWidget(
            ShinphonyPulseWidgetProvider::class.java,
            R.layout.widget_shinphony_pulse,
        )
        val localizedCopy = PushDisplayCopy(
            widgetTitle = "会话脉冲",
            widgetEmpty = "一切平静",
            widgetNeedsYouCountFormat = "%1\$d 项待处理",
            widgetWorkingCountFormat = "%1\$d 个运行中",
        )
        ShinphonyPulseWidgetUpdater.update(
            context = context,
            snapshot = sampleSnapshot(needsYou = 1, working = 2, titles = listOf("Build Review")),
            copy = localizedCopy,
        )

        // Simulate process death by clearing in-memory cache ONLY (keeping persisted state on disk).
        ShinphonyPulseWidgetUpdater.clearInMemoryCacheForTesting()
        assertEquals(null, ShinphonyPulseWidgetUpdater.lastSnapshot)

        val provider = ShinphonyPulseWidgetProvider()
        provider.onUpdate(context, appWidgetManager, intArrayOf(widgetId))
        val restored = shadowManager.getViewFor(widgetId)
        assertEquals("会话脉冲", restored.findViewById<TextView>(R.id.widget_pulse_title).text.toString())
        assertEquals("Build Review", restored.findViewById<TextView>(R.id.widget_pulse_item_1).text.toString())
        assertEquals("1 项待处理", restored.findViewById<TextView>(R.id.widget_pulse_needs_you_badge).text.toString())
    }
}
