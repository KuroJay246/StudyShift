package app.shiftstudy.mobile

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.util.Log
import org.json.JSONObject
import java.util.concurrent.Executors

internal fun shouldRefreshAllWidgets(action: String?): Boolean = action in setOf(
    ScheduleWidgetRefreshScheduler.ACTION_BOUNDARY,
    Intent.ACTION_BOOT_COMPLETED,
    Intent.ACTION_MY_PACKAGE_REPLACED,
    Intent.ACTION_DATE_CHANGED,
    Intent.ACTION_TIME_CHANGED,
    Intent.ACTION_TIMEZONE_CHANGED,
    Intent.ACTION_CONFIGURATION_CHANGED,
)

internal fun hasCountdownWidget(widgetTypes: Collection<Int>): Boolean =
    widgetTypes.any { it == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT }

internal fun installedWidgetTypes(
    idsForProvider: (Class<out ScheduleWidgetProvider>) -> IntArray,
    savedType: (id: Int, defaultType: Int) -> Int,
): List<Int> = ScheduleWidgetProvider.widgetProviders.flatMap { provider ->
    val defaultType = ScheduleWidgetProvider.defaultType(provider.name)
    idsForProvider(provider).map { id -> widgetTypeForProvider(provider.name, savedType(id, defaultType)) }
}

internal val projectedWidgetEventLists = listOf("today", "upcoming")

// A launcher can reject one view or remove a widget during a refresh.
// Still attempt every independent redraw and the next scheduled boundary.
internal fun refreshWidgetBatch(
    targets: List<() -> IntArray>,
    update: (Int) -> Unit,
    reschedule: (Long) -> Unit,
    nowMillis: () -> Long = System::currentTimeMillis,
): Boolean {
    // A slow launcher can cross a shift boundary or midnight while redrawing.
    // Select the next edge from the first render so it cannot be skipped.
    val batchStart = nowMillis()
    var complete = true
    for (lookup in targets) {
        val ids = try {
            lookup()
        } catch (_: Exception) {
            complete = false
            continue
        }
        for (id in ids) {
            try {
                update(id)
            } catch (_: Exception) {
                complete = false
            }
        }
    }
    return try {
        reschedule(batchStart)
        complete
    } catch (_: Exception) {
        false
    }
}

// Broadcast refreshes on the executor can finish after a foreground save or
// resize. Prepare outside the monitor, then submit only the current request.
// Tokens exist just for in-flight work, independently for each launcher ID.
internal class WidgetPublicationGate {
    private val active = mutableMapOf<Int, Any>()

    fun <T> publish(id: Int, prepare: () -> T, submit: (T) -> Unit) {
        val token = Any()
        synchronized(active) { active[id] = token }
        try {
            val prepared = prepare()
            synchronized(active) {
                if (active[id] === token) submit(prepared)
            }
        } finally {
            synchronized(active) {
                if (active[id] === token) active.remove(id)
            }
        }
    }
}

private object WidgetRefreshExecutor {
    private val executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "studyshift-widget-refresh").apply { isDaemon = true }
    }

    fun execute(task: () -> Unit) = executor.execute(task)
}

internal object ScheduleWidgetRefreshScheduler {
    const val ACTION_BOUNDARY = "app.shiftstudy.action.WIDGET_BOUNDARY"
    private const val REQUEST_CODE = 7842

    private val alarmGate = WidgetPublicationGate()

    fun reschedule(context: Context, referenceMillis: Long = System.currentTimeMillis()) =
        alarmGate.publish(REQUEST_CODE, { prepareAlarm(context, referenceMillis) }, { it() })

    private fun prepareAlarm(context: Context, referenceMillis: Long): () -> Unit {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val operation = pendingIntent(context)
        val widgetManager = android.appwidget.AppWidgetManager.getInstance(context)
        val widgetPreferences = context.getSharedPreferences(
            ScheduleWidgetConfigureActivity.PREFERENCES,
            Context.MODE_PRIVATE,
        )
        val widgetTypes = installedWidgetTypes(
            idsForProvider = { widgetManager.getAppWidgetIds(android.content.ComponentName(context, it)) },
            savedType = { id, defaultType ->
                widgetPreferences.getInt(ScheduleWidgetConfigureActivity.typeKey(id), defaultType)
            },
        )
        if (widgetTypes.isEmpty()) {
            return { manager.cancel(operation) }
        }
        val snapshot = context.getSharedPreferences("shift_study_widget", Context.MODE_PRIVATE)
            .getString("schedule_snapshot_v1", null)
        val boundary = snapshot
            ?.let(::projectedWidgetIntervals)
            ?.let {
                nextWidgetProjectionRefreshAt(
                    intervals = it,
                    nowMillis = referenceMillis,
                    refreshCountdown = hasCountdownWidget(widgetTypes),
                )
            }

        if (boundary == null) {
            return { manager.cancel(operation) }
        }

        // Refresh at the next timed edge, countdown tick or local day boundary.
        // Android can defer inexact alarms while idle; the provider's
        // 30-minute update remains the fallback on battery-restricted devices.
        return { manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, boundary, operation) }
    }

    private fun pendingIntent(context: Context) = PendingIntent.getBroadcast(
        context,
        REQUEST_CODE,
        Intent(context, ScheduleWidgetRefreshReceiver::class.java).setAction(ACTION_BOUNDARY),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun projectedWidgetIntervals(snapshot: String): List<Pair<Long, Long>>? =
        runCatching {
            val root = JSONObject(snapshot)
            if (!isSupportedWidgetSnapshotSchema(root.optInt("schemaVersion"))) return null
            val intervals = mutableListOf<Pair<Long, Long>>()
            fun collect(event: JSONObject) {
                val values = event.optJSONArray("intervals") ?: return
                for (index in 0 until values.length()) {
                    val interval = values.optJSONObject(index) ?: continue
                    val start = interval.optLong("startEpochMillis", Long.MIN_VALUE)
                    val end = interval.optLong("endEpochMillis", Long.MIN_VALUE)
                    if (start != Long.MIN_VALUE && end != Long.MIN_VALUE && end > start) {
                        intervals += start to end
                    }
                }
            }
            for (key in projectedWidgetEventLists) {
                val events = root.optJSONArray(key) ?: continue
                for (index in 0 until events.length()) {
                    events.optJSONObject(index)?.let(::collect)
                }
            }
            val nextByFilter = root.optJSONObject("nextByFilter")
            nextByFilter?.keys()?.forEach { key ->
                nextByFilter.optJSONObject(key)?.let(::collect)
            }
            intervals
        }.getOrNull()

    fun refreshAndReschedule(context: Context, ids: IntArray? = null): Boolean {
        val manager = AppWidgetManager.getInstance(context)
        val targets = if (ids == null) {
            ScheduleWidgetProvider.widgetProviders.map { provider ->
                { manager.getAppWidgetIds(ComponentName(context, provider)) }
            }
        } else {
            listOf({ ids })
        }
        val complete = refreshWidgetBatch(
            targets = targets,
            update = { ScheduleWidgetViews.update(context, manager, it) },
            reschedule = { reschedule(context, it) },
        )
        if (!complete) Log.w("StudyShiftWidget", "Widget refresh incomplete")
        return complete
    }

    fun cancel(context: Context) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarmGate.publish(REQUEST_CODE, { pendingIntent(context) }, { manager.cancel(it) })
    }
}

class ScheduleWidgetRefreshReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!shouldRefreshAllWidgets(intent.action)) return

        val pendingResult = goAsync()
        val appContext = context.applicationContext
        WidgetRefreshExecutor.execute {
            try {
                ScheduleWidgetRefreshScheduler.refreshAndReschedule(appContext)
            } catch (error: Exception) {
                Log.e("StudyShiftWidget", "Could not refresh schedule widgets", error)
            } finally {
                pendingResult.finish()
            }
        }
    }
}
