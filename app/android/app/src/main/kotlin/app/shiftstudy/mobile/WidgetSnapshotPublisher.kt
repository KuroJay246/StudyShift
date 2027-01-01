package app.shiftstudy.mobile

import android.content.Context

internal enum class WidgetSaveOutcome { SAVED, WRITE_FAILED, REDRAW_FAILED, RESET }

/** Keep only the newest pending projection, acknowledging all covered requests
 * with its real result. Only the preference commit shares a lock with reset. */
internal class WidgetSnapshotPublisher(
    private val dispatch: (() -> Unit) -> Unit,
    private val persist: (String) -> Boolean,
    private val redraw: () -> Boolean,
) {
    private class Pending(var snapshot: String, val epoch: Long) {
        val results = mutableListOf<(WidgetSaveOutcome) -> Unit>()
    }

    private val writeLock = Any()
    @Volatile private var epoch = 0L
    private var pending: Pending? = null

    @Synchronized
    fun enqueue(snapshot: String, complete: (WidgetSaveOutcome) -> Unit) {
        val queued = pending
        if (queued != null) {
            queued.snapshot = snapshot
            queued.results.add(complete)
            return
        }
        val task = Pending(snapshot, epoch)
        task.results.add(complete)
        pending = task
        dispatch {
            synchronized(this) { if (pending === task) pending = null }
            val saved = synchronized(writeLock) {
                if (epoch != task.epoch) WidgetSaveOutcome.RESET
                else if (runCatching { persist(task.snapshot) }.getOrDefault(false)) WidgetSaveOutcome.SAVED
                else WidgetSaveOutcome.WRITE_FAILED
            }
            val outcome = when {
                saved != WidgetSaveOutcome.SAVED -> saved
                !runCatching(redraw).getOrDefault(false) -> WidgetSaveOutcome.REDRAW_FAILED
                else -> WidgetSaveOutcome.SAVED
            }
            task.results.forEach { it(if (epoch == task.epoch) outcome else WidgetSaveOutcome.RESET) }
        }
    }

    @Synchronized
    fun invalidateBeforeReset() {
        synchronized(writeLock) { epoch++ }
        pending = null
    }
}

internal object WidgetSnapshotDelivery {
    private var instance: WidgetSnapshotPublisher? = null

    @Synchronized
    fun publisher(app: Context): WidgetSnapshotPublisher = instance ?: WidgetSnapshotPublisher(
        dispatch = WidgetRefreshExecutor::execute,
        persist = { snapshot ->
            app.getSharedPreferences("shift_study_widget", Context.MODE_PRIVATE)
                .edit().putString("schedule_snapshot_v1", snapshot).commit()
        },
        redraw = { ScheduleWidgetRefreshScheduler.refreshAndReschedule(app) },
    ).also { instance = it }
}
