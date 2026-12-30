package app.shiftstudy.mobile

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.pathprovider.PathProviderPlugin

/** One persisted wakeup and an optional recovery pass. Engine state is main thread only. */
class ReminderRefillJob : JobService() {
    companion object {
        private const val CHANNEL = "app.shiftstudy/reminder_refill"
        private const val FIRST = 62201
        private const val SECOND = 62202
        private const val RECOVERY = 62203
        private var ui: FlutterEngine? = null
        private var active: ReminderRefillJob? = null

        // Called on the receiver's serial executor. Never displace a persisted
        // refill until the normal planner has successfully reconciled alarms.
        internal fun requestRecovery(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.getPendingJob(RECOVERY) != null) return
            val job = JobInfo.Builder(RECOVERY, ComponentName(context, ReminderRefillJob::class.java))
                .setMinimumLatency(10_000L)
                .build()
            check(scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS) {
                "Reminder recovery could not be scheduled."
            }
        }

        fun attach(context: Context, engine: FlutterEngine) {
            // UI initialization supersedes an in-flight headless snapshot.
            active?.finish(retry = true)
            ui = engine
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                .setMethodCallHandler { call, result ->
                    when {
                        call.method != "schedule" -> result.notImplemented()
                        ui !== engine -> result.success(null)
                        schedule(context, (call.arguments as? Number)?.toLong()) -> result.success(null)
                        else -> result.error("refill_failed", "Unable to schedule reminder refresh.", null)
                    }
                }
        }

        fun detach(engine: FlutterEngine) {
            if (ui === engine) ui = null
        }

        // Alternating IDs let a running job enqueue its successor without
        // cancelling itself. Foreground sync removes any obsolete successor.
        private fun schedule(context: Context, delay: Long?): Boolean = runCatching {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            val running = active?.params?.jobId
            val next = if (running == FIRST) SECOND else FIRST
            if (delay != null) {
                val info = JobInfo.Builder(next, ComponentName(context, ReminderRefillJob::class.java))
                    .setPersisted(true)
                    .setMinimumLatency(delay.coerceAtLeast(10_000L))
                    .build()
                if (scheduler.schedule(info) != JobScheduler.RESULT_SUCCESS) return false
            }
            for (id in listOf(FIRST, SECOND)) {
                if (id != running && (delay == null || id != next)) scheduler.cancel(id)
            }
            true
        }.getOrDefault(false)
    }

    private val handler = Handler(Looper.getMainLooper())
    private var params: JobParameters? = null
    private var worker: FlutterEngine? = null
    private val timeout = Runnable { finish(retry = true) }

    override fun onStartJob(job: JobParameters): Boolean {
        if (active != null) {
            handler.post { jobFinished(job, job.jobId != RECOVERY) }
            return true
        }
        active = this
        params = job
        handler.postDelayed(timeout, 60_000L)
        handler.post {
            if (params !== job) return@post
            try {
                val foreground = ui
                if (foreground != null) {
                    // Reuse the UI isolate's normal serialized reconciliation.
                    MethodChannel(foreground.dartExecutor.binaryMessenger, CHANNEL)
                        .invokeMethod("refresh", null, object : MethodChannel.Result {
                            override fun success(result: Any?) = complete(false)
                            override fun error(code: String, message: String?, details: Any?) = complete(true)
                            override fun notImplemented() = complete(true)
                            private fun complete(retry: Boolean) {
                                if (params === job) finish(retry)
                            }
                        })
                } else {
                    startWorker(job)
                }
            } catch (_: Exception) {
                finish(retry = true)
            }
        }
        return true
    }

    private fun startWorker(job: JobParameters) {
        val engine = FlutterEngine(applicationContext, null, false)
        worker = engine
        engine.plugins.add(PathProviderPlugin())
        engine.plugins.add(FlutterLocalNotificationsPlugin())
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                result.success(null)
                handler.post {
                    if (params === job && worker === engine) {
                        finish(call.method != "done" || !schedule(this, (call.arguments as? Number)?.toLong()))
                    }
                }
            }
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(
                FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                "refillStudyShiftReminders",
            ),
        )
    }

    override fun onStopJob(job: JobParameters): Boolean {
        if (params?.jobId == job.jobId) release()
        return job.jobId != RECOVERY
    }

    private fun finish(retry: Boolean) {
        val job = params ?: return
        release()
        jobFinished(job, retry && job.jobId != RECOVERY)
    }

    private fun release() {
        handler.removeCallbacks(timeout)
        params = null
        active = null
        worker?.destroy()
        worker = null
    }
}
