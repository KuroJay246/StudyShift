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
import org.json.JSONTokener
import java.time.Instant
import java.time.LocalDate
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

// A failed lookup does not prove a countdown was removed. Keep uncertainty
// separate from the IDs we actually found, including on an empty scan.
internal class WidgetScanStatus(private val savedContent: (Int) -> Int? = { null }) {
    var complete = true
        private set
    private var countdownUnknown = false

    private val nextFilters = mutableSetOf<Int>()

    fun foundNext(provider: String, id: Int) {
        try {
            nextFilters.add(widgetContentForProvider(provider, savedContent(id)))
        } catch (_: Exception) {
            // Keep the known layout even when its filter cannot be read.
            missing(ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT)
        }
    }

    // Keep minute refreshes conservative for old snapshots and incomplete scans.
    fun countdownFilters(kind: String, fallbackKey: String? = null): Collection<Int>? =
        if (countdownUnknown || nextFilters.isEmpty() || (kind.isBlank() && fallbackKey == null)) null
        else nextFilters.filter { filter ->
            if (fallbackKey != null) nextProjectionKey(filter) == fallbackKey
            else kind.isBlank() || matchesWidgetContentFilter(filter, kind)
        }

    fun missing(defaultType: Int) {
        complete = false
        if (defaultType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT) countdownUnknown = true
    }

    fun needsCountdown(types: Collection<Int>): Boolean =
        types.isNotEmpty() && (countdownUnknown || hasCountdownWidget(types))
}

internal fun installedWidgetTypes(
    idsForProvider: (Class<out ScheduleWidgetProvider>) -> IntArray,
    savedType: (id: Int, defaultType: Int) -> Int,
    onIncomplete: (Int) -> Unit = {},
    onNext: (String, Int) -> Unit = { _, _ -> },
    deletedIds: IntArray = intArrayOf(),
): List<Int> = buildList {
    // Keep the same failure isolation as the redraw loop. A partial scan can
    // still schedule the next boundary for every readable launcher instance.
    for (provider in ScheduleWidgetProvider.widgetProviders) {
        val defaultType = ScheduleWidgetProvider.defaultType(provider.name)
        val ids = try {
            idsForProvider(provider)
        } catch (_: Exception) {
            onIncomplete(defaultType)
            continue
        }
        for (id in ids) {
            // Launcher inventory can lag behind onDeleted. Do not keep a
            // removed countdown alive, even if its old settings are gone.
            if (id in deletedIds) continue
            val type = try {
                savedType(id, defaultType)
            } catch (_: Exception) {
                onIncomplete(defaultType)
                continue
            }
            val effectiveType = widgetTypeForProvider(provider.name, type)
            add(effectiveType)
            if (effectiveType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT) onNext(provider.name, id)
        }
    }
}

internal val projectedWidgetEventLists = listOf("today", "upcoming")

// A partial snapshot must not evict the last usable launcher views and
// cancel their shared alarm. Validate the envelope before committing it.
internal fun isPublishableWidgetSnapshot(encoded: String): Boolean = runCatching {
    val input = JSONTokener(encoded)
    val root = input.nextValue() as? JSONObject ?: return false
    if (input.nextClean().code != 0) return false
    if (root.has("coverageIncomplete")) return root.isWidgetCoverageNotice()
    acceptsWidgetSnapshot(
        root.opt("schemaVersion"),
        root.opt("generatedAtUtc"),
        root.opt("localDate"),
        root.opt("throughDate"),
    ) { root.optJSONArray(it) != null }
}.getOrDefault(false)

internal fun JSONObject.isWidgetCoverageNotice() =
    acceptsWidgetCoverageNotice(keys().asSequence().associateWith { opt(it) })

internal fun acceptsWidgetCoverageNotice(fields: Map<String, Any?>): Boolean {
    if (fields["coverageIncomplete"] != true ||
        fields.keys.any { it !in setOf("coverageIncomplete", "generatedAtUtc", "localDate", "deviceTimeZoneId") } ||
        ("deviceTimeZoneId" in fields && fields["deviceTimeZoneId"] !is String)
    ) return false
    return runCatching {
        Instant.parse(fields["generatedAtUtc"] as String)
        LocalDate.parse(fields["localDate"] as String)
    }.isSuccess
}

internal fun acceptsWidgetSnapshot(
    schema: Any?,
    generated: Any?,
    start: Any?,
    end: Any?,
    hasArray: (String) -> Boolean,
): Boolean {
    if (schema !is Int || !isSupportedWidgetSnapshotSchema(schema) ||
        generated !is String || start !is String || end !is String
    ) return false
    // Do not order publications by wall clock. The app reserves generation
    // before reading, and device time can legitimately move backwards.
    val usable = runCatching {
        Instant.parse(generated)
        !LocalDate.parse(end).isBefore(LocalDate.parse(start))
    }.getOrDefault(false)
    if (!usable || !projectedWidgetEventLists.all(hasArray)) return false
    return schema < 8 || (hasArray("week") && hasArray("monthDays") && hasArray("actualWorkSessions"))
}

// A launcher can reject one view or remove a widget during a refresh.
// Still attempt every independent redraw and the next scheduled boundary.
internal fun refreshWidgetBatch(
    targets: List<() -> IntArray>,
    update: (Int) -> Unit,
    reschedule: (Long) -> Unit,
    nowMillis: () -> Long = System::currentTimeMillis,
    requestedIds: IntArray? = null,
    deletedIds: IntArray = intArrayOf(),
    lastBoundaryMillis: Long? = null,
): Boolean {
    // A slow launcher can cross a shift boundary or midnight while redrawing.
    // Select the next edge from the first render so it cannot be skipped.
    val batchStart = nowMillis()
    var complete = true
    // All providers share one alarm. Catch up siblings before a targeted
    // callback replaces a late alarm, including after process loss when
    // the previous deadline is unknown. The host may still list deleted IDs.
    val lookups = buildList<() -> IntArray> {
        if (requestedIds != null) add { requestedIds }
        if (requestedIds == null || lastBoundaryMillis == null || batchStart >= lastBoundaryMillis) {
            addAll(targets)
        }
    }
    val handled = deletedIds.toMutableSet()
    for (lookup in lookups) {
        val ids = try {
            lookup()
        } catch (_: Exception) {
            complete = false
            continue
        }
        for (id in ids) {
            if (!handled.add(id)) continue
            try {
                update(id)
            } catch (_: Exception) {
                complete = false
            }
        }
    }
    return try {
        // A backward clock correction can put a previously elapsed start
        // back in the future while this batch is still talking to the host.
        reschedule(minOf(batchStart, nowMillis()))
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

    fun discard(ids: IntArray) {
        // Invalidate only work already in flight. A later reuse of this ID
        // must be able to publish its own layout without a tombstone.
        synchronized(active) {
            for (id in ids) active.remove(id)
        }
    }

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

internal object WidgetRefreshExecutor {
    private val executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "studyshift-widget-refresh").apply { isDaemon = true }
    }

    fun execute(task: () -> Unit) = executor.execute(task)
}

// A delivered boundary alarm is one-shot. If every inventory lookup failed,
// rearm the same alarm once, without postponing an earlier known boundary.
internal fun widgetScanRetryAt(
    now: Long, previous: Long?, alreadyRetried: Boolean,
): Long? {
    if (alreadyRetried) return null
    val retry = now + 15 * 60_000L
    return minOf(previous?.takeIf { it > now } ?: retry, retry)
}

internal object ScheduleWidgetRefreshScheduler {
    const val ACTION_BOUNDARY = "app.shiftstudy.action.WIDGET_BOUNDARY"
    const val EXTRA_SCAN_RETRY = "widgetScanRetry"
    private const val REQUEST_CODE = 7842

    private val alarmGate = WidgetPublicationGate()
    @Volatile private var lastBoundaryMillis: Long? = null

    private fun reschedule(context: Context, referenceMillis: Long, deletedIds: IntArray, retry: Boolean): Boolean {
        var complete = true
        alarmGate.publish(
            REQUEST_CODE,
            prepare = { prepareAlarm(context, referenceMillis, deletedIds, retry) },
            submit = { complete = it() },
        )
        return complete
    }

    private fun prepareAlarm(context: Context, referenceMillis: Long, deletedIds: IntArray, retry: Boolean): () -> Boolean {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val widgetManager = android.appwidget.AppWidgetManager.getInstance(context)
        val widgetPreferences = context.getSharedPreferences(
            ScheduleWidgetConfigureActivity.PREFERENCES,
            Context.MODE_PRIVATE,
        )
        val scan = WidgetScanStatus { id ->
            widgetPreferences.getInt(
                ScheduleWidgetConfigureActivity.contentKey(id), ScheduleWidgetConfigureActivity.CONTENT_ALL,
            )
        }
        val widgetTypes = installedWidgetTypes(
            idsForProvider = { widgetManager.getAppWidgetIds(android.content.ComponentName(context, it)) },
            savedType = { id, defaultType ->
                widgetPreferences.getInt(ScheduleWidgetConfigureActivity.typeKey(id), defaultType)
            },
            onIncomplete = scan::missing,
            onNext = scan::foundNext,
            deletedIds = deletedIds,
        )
        val snapshot = if (widgetTypes.isEmpty()) null else
            context.getSharedPreferences("shift_study_widget", Context.MODE_PRIVATE)
                .getString("schedule_snapshot_v1", null)
        val boundary = snapshot
            ?.let { projectedWidgetIntervals(it, scan) }
            ?.let {
                it.next(
                    nowMillis = referenceMillis,
                    refreshCountdown = scan.needsCountdown(widgetTypes),
                )
            }

        return {
            val previous = lastBoundaryMillis
            lastBoundaryMillis = null
            if (boundary != null) {
                // Android can defer inexact alarms while idle. The provider's
                // 30-minute update remains the fallback on restricted devices.
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, boundary, pendingIntent(context))
                if (scan.complete) lastBoundaryMillis = boundary
            } else if (scan.complete) {
                // An incomplete scan cannot prove the last widget was removed.
                manager.cancel(pendingIntent(context))
            } else if (widgetTypes.isEmpty()) {
                widgetScanRetryAt(System.currentTimeMillis(), previous, retry)?.let {
                    manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, it, pendingIntent(context, retry = true))
                }
            }
            scan.complete
        }
    }

    private fun pendingIntent(context: Context, retry: Boolean = false) = PendingIntent.getBroadcast(
        context,
        REQUEST_CODE,
        Intent(context, ScheduleWidgetRefreshReceiver::class.java)
            .setAction(ACTION_BOUNDARY).putExtra(EXTRA_SCAN_RETRY, retry),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun projectedWidgetIntervals(snapshot: String, scan: WidgetScanStatus): WidgetRefreshIntervals? =
        runCatching {
            val root = JSONObject(snapshot)
            if (root.optBoolean("coverageIncomplete") ||
                !matchesWidgetZone(root.optString("deviceTimeZoneId"), java.time.ZoneId.systemDefault())
            ) return null
            val schema = root.optInt("schemaVersion")
            if (!isSupportedWidgetSnapshotSchema(schema)) return null
            val intervals = WidgetRefreshIntervals(
                schema,
                LocalDate.parse(root.getString("localDate")),
                LocalDate.parse(root.getString("throughDate")),
            )
            fun collect(event: JSONObject, fallbackKey: String? = null, inUpcoming: Boolean = true) {
                val values = event.optJSONArray("intervals") ?: return
                val completed = event.optBoolean("isCompleted")
                // Match Next's separate lookup for a preselected timed fallback.
                val dayOff = fallbackKey == null && event.optBoolean("isDayOff")
                val filters = if (inUpcoming) scan.countdownFilters(event.optString("kind"), fallbackKey)
                    else emptyList()
                for (index in 0 until values.length()) {
                    val interval = values.optJSONObject(index) ?: continue
                    val start = interval.optLong("startEpochMillis", Long.MIN_VALUE)
                    val end = interval.optLong("endEpochMillis", Long.MIN_VALUE)
                    if (start != Long.MIN_VALUE && end != Long.MIN_VALUE && end > start) {
                        intervals.add(start, end, completed, dayOff, filters)
                    }
                }
            }
            for (key in projectedWidgetEventLists) {
                val events = root.optJSONArray(key) ?: continue
                for (index in 0 until events.length()) {
                    events.optJSONObject(index)?.let { collect(it, inUpcoming = key == "upcoming") }
                }
            }
            val nextByFilter = root.optJSONObject("nextByFilter")
            nextByFilter?.keys()?.forEach { key ->
                nextByFilter.optJSONObject(key)?.let { collect(it, fallbackKey = key) }
            }
            intervals
        }.getOrNull()

    fun refreshAndReschedule(
        context: Context,
        ids: IntArray? = null,
        deletedIds: IntArray = intArrayOf(),
        retry: Boolean = false,
    ): Boolean {
        val manager = AppWidgetManager.getInstance(context)
        val targets = ScheduleWidgetProvider.widgetProviders.map { provider ->
            { manager.getAppWidgetIds(ComponentName(context, provider)) }
        }
        var alarmComplete = true
        val redrawComplete = refreshWidgetBatch(
            targets = targets,
            requestedIds = ids,
            deletedIds = deletedIds,
            lastBoundaryMillis = lastBoundaryMillis,
            update = { ScheduleWidgetViews.update(context, manager, it) },
            reschedule = { alarmComplete = reschedule(context, it, deletedIds, retry) },
        )
        val complete = redrawComplete && alarmComplete
        if (!complete) {
            lastBoundaryMillis = null
            Log.w("StudyShiftWidget", "Widget refresh incomplete")
        }
        return complete
    }

    fun cancel(context: Context) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarmGate.publish(REQUEST_CODE, { pendingIntent(context) }) {
            lastBoundaryMillis = null
            manager.cancel(it)
        }
    }
}

class ScheduleWidgetRefreshReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!shouldRefreshAllWidgets(intent.action)) return

        val pendingResult = goAsync()
        val appContext = context.applicationContext
        WidgetRefreshExecutor.execute {
            try {
                ScheduleWidgetRefreshScheduler.refreshAndReschedule(
                    appContext,
                    retry = intent.getBooleanExtra(ScheduleWidgetRefreshScheduler.EXTRA_SCAN_RETRY, false),
                )
            } catch (error: Exception) {
                Log.e("StudyShiftWidget", "Could not refresh schedule widgets", error)
            } finally {
                pendingResult.finish()
            }
        }
    }
}
