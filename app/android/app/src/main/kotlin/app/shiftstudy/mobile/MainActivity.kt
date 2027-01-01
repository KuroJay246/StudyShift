package app.shiftstudy.mobile

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.location.Address
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Bundle
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.provider.CalendarContract
import android.provider.AlarmClock
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import org.json.JSONObject
import android.os.Build
import java.io.IOException
import java.io.InputStream
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import dev.dint.cryptography_flutter.CryptographyFlutterPlugin
import io.flutter.plugins.pathprovider.PathProviderPlugin
import java.time.ZoneId
import java.time.Instant

private const val SECURITY_PREFERENCES = "studyshift_security"
private const val SECURE_SCREEN_ENABLED = "secure_screen_enabled"

/** Apply the same saved protection to each StudyShift window showing schedule data. */
internal fun Activity.applyStoredScreenPrivacy() {
    val secure = getSharedPreferences(SECURITY_PREFERENCES, android.content.Context.MODE_PRIVATE)
        .getBoolean(SECURE_SCREEN_ENABLED, false)
    if (secure) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    } else {
        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}

class MainActivity : FlutterActivity() {
    private var pendingPicker: PendingDocumentPicker? = null
    private val pendingBackupSaveStore by lazy { PendingBackupSaveStore(noBackupFilesDir) }
    private var offeredTableSource: Uri? = null
    private var pendingImportOcrUri: Uri? = null
    private var pendingImportOcrName: String? = null
    private var applyLauncherIconAfterLeaving = false
    private var pendingLocationResult: MethodChannel.Result? = null
    private val locationRequestCode = 7210
    private val followPermissionCode = 7211
    private val weatherFixes = WeatherFixLifecycle()

    override fun onPause() {
        weatherFixes.pause()
        super.onPause()
    }

    private val locationHandler = Handler(Looper.getMainLooper())

    override fun onResume() {
        super.onResume()
        weatherFixes.resume()
        UpdateInstallStatusReceiver.dismissUpdateNotice(this)
    }

    override fun onDestroy() {
        weatherFixes.pause()
        pendingLocationResult?.error("location_interrupted", "Location check interrupted.", null)
        pendingLocationResult = null
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        applySplashScreenTheme()
        super.onCreate(savedInstanceState)
        applyStoredScreenPrivacy()
        publishWidgetPickerPreview()
    }

    /** Seed the first Flutter frame with the appearance already used by Android's splash. */
    override fun getDartEntrypointArgs(): List<String>? {
        val preferences = getSharedPreferences("startup_appearance", MODE_PRIVATE)
        return listOf(
            preferences.getString("theme", "").orEmpty(),
            preferences.getString("accentTheme", "").orEmpty(),
            // Deliver the tap with the first frame even if the platform channel is busy.
            intent.getStringExtra(EXTRA_SCHEDULE_DESTINATION).orEmpty(),
        )
    }

    private fun publishWidgetPickerPreview() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return

        val preferences = getSharedPreferences("studyshift_widget_preview", MODE_PRIVATE)
        if (preferences.getInt("published_version", 0) >= WidgetPickerPreviewCatalog.version) return

        val manager = AppWidgetManager.getInstance(this)
        val previews = WidgetPickerPreviewCatalog.entries()
        val publishedResults = previews.map { preview ->
            runCatching {
                manager.setWidgetPreview(
                    ComponentName(this, preview.providerClass),
                    android.appwidget.AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN,
                    android.widget.RemoteViews(packageName, preview.layoutResource),
                )
            }.getOrDefault(false)
        }
        if (publishedResults.all { it }) {
            preferences.edit().putInt("published_version", WidgetPickerPreviewCatalog.version).apply()
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ReminderRefillJob.detach(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ReminderRefillJob.attach(applicationContext, flutterEngine)
        // Release builds can encounter a stale, ignored GeneratedPluginRegistrant
        // left by an older Flutter/plugin resolution. Register required Android
        // plugins as a guarded fallback so storage and encryption still work;
        // the presence check avoids duplicate registration when Flutter already
        // registered them.
        if (!flutterEngine.plugins.has(PathProviderPlugin::class.java)) {
            flutterEngine.plugins.add(PathProviderPlugin())
        }
        if (!flutterEngine.plugins.has(CryptographyFlutterPlugin::class.java)) {
            flutterEngine.plugins.add(CryptographyFlutterPlugin())
        }
        if (!flutterEngine.plugins.has(FlutterLocalNotificationsPlugin::class.java)) {
            flutterEngine.plugins.add(FlutterLocalNotificationsPlugin())
        }
        // Synthetic-only end-to-end seam for the isolated visualReview debug
        // flavor. It uses ScheduleOcrReader's production PDF/OCR path and is
        // never registered by Personal, Review, or any release build.
        if (BuildConfig.DEBUG && BuildConfig.FLAVOR == "visualReview") {
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                "app.shiftstudy/debug_ocr",
            ).setMethodCallHandler { call, result ->
                if (call.method != "extractSyntheticRosterPdf") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val pdfBytes = call.argument<ByteArray>("pdfBytes")
                if (pdfBytes == null || pdfBytes.size !in 8..(512 * 1024) ||
                    !pdfBytes.decodeToString(endIndex = 5).startsWith("%PDF-")
                ) {
                    result.error(
                        "invalid_synthetic_pdf",
                        "Provide a generated PDF smaller than 512 KB.",
                        null,
                    )
                    return@setMethodCallHandler
                }
                val fixture = try {
                    java.io.File.createTempFile(
                        "studyshift-synthetic-ocr-",
                        ".pdf",
                        cacheDir,
                    ).also { it.writeBytes(pdfBytes) }
                } catch (_: Exception) {
                    result.error(
                        "synthetic_pdf_unavailable",
                        "The generated test PDF could not be staged locally.",
                        null,
                    )
                    return@setMethodCallHandler
                }
                Thread({
                    try {
                        val document = ScheduleOcrReader.extract(
                            applicationContext,
                            Uri.fromFile(fixture),
                            "synthetic-color-roster.pdf",
                            rosterTable = true,
                            forceVisualVerification =
                                call.argument<Boolean>("forceVisualVerification") == true,
                        )
                        runOnUiThread {
                            result.success(
                                mapOf(
                                    "name" to "synthetic-color-roster.pdf",
                                    "text" to document.text,
                                    "tokens" to document.tokens.toJsonWithinLimit(),
                                    "extractionId" to document.extractionRunId,
                                    "visualVerificationIncomplete" to
                                        document.visualVerificationIncomplete,
                                ),
                            )
                        }
                    } catch (_: Exception) {
                        runOnUiThread {
                            result.error(
                                "synthetic_ocr_failed",
                                "The generated roster could not be read by the on-device reader.",
                                null,
                            )
                        }
                    } finally {
                        fixture.delete()
                    }
                }, "studyshift-synthetic-ocr").start()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/app_version")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> {
                        val packageFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            PackageManager.GET_SIGNING_CERTIFICATES
                        } else {
                            @Suppress("DEPRECATION")
                            PackageManager.GET_SIGNATURES
                        }
                        val packageInfo = packageManager.getPackageInfo(packageName, packageFlags)
                        result.success(
                            mapOf(
                                "name" to packageInfo.versionName.orEmpty(),
                                "updated" to (packageInfo.lastUpdateTime > packageInfo.firstInstallTime),
                                "code" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                    packageInfo.longVersionCode
                                } else {
                                    @Suppress("DEPRECATION")
                                    packageInfo.versionCode.toLong()
                                },
                                "packageName" to packageName,
                                "buildType" to BuildConfig.BUILD_TYPE,
                                "signingCertificateSha256" to
                                    StudyShiftUpdateInstaller.signingCertificateSha256(packageInfo),
                            ),
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/app_updates")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceProfile" -> {
                        val packageFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            PackageManager.GET_SIGNING_CERTIFICATES
                        } else {
                            @Suppress("DEPRECATION")
                            PackageManager.GET_SIGNATURES
                        }
                        val packageInfo = packageManager.getPackageInfo(packageName, packageFlags)
                        result.success(
                            mapOf(
                                "packageName" to packageName,
                                "versionName" to packageInfo.versionName.orEmpty(),
                                "versionCode" to StudyShiftUpdateInstaller.versionCode(packageInfo),
                                "installPending" to StudyShiftUpdateInstaller.hasPendingInstall(
                                    packageManager,
                                    packageName,
                                ),
                                "signingCertificateSha256" to
                                    StudyShiftUpdateInstaller.signingCertificateSha256(packageInfo),
                                "sdk" to Build.VERSION.SDK_INT,
                                "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                            ),
                        )
                    }
                    "downloadUpdate", "updateProgress", "cancelUpdate" -> {
                        try {
                            val arg = requireNotNull(call.arguments as? String)
                            when (call.method) {
                                "downloadUpdate" -> UpdateDownloadService.start(this, arg)
                                "cancelUpdate" -> UpdateDownloadService.cancel(arg)
                            }
                            result.success(if (call.method == "updateProgress") UpdateDownloadService.progress(arg) else null)
                        } catch (_: Exception) {
                            result.error("UPDATE_TRANSFER", "Could not start the update download.", null)
                        }
                    }
                    "canInstallPackages" -> result.success(packageManager.canRequestPackageInstalls())
                    "updateDirectory" -> {
                        try {
                            result.success(
                                StudyShiftUpdateInstaller.updateDirectory(this).absolutePath,
                            )
                        } catch (error: Exception) {
                            result.error("UPDATE_STORAGE", error.message, null)
                        }
                    }
                    "requestInstallPermission" -> {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                                    data = Uri.parse("package:$packageName")
                                },
                            )
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                    "installVerifiedApk" -> {
                        val apkPath = call.argument<String>("path")
                        val targetPackage = call.argument<String>("applicationId")
                        val version = call.argument<String>("version")
                        val versionCode = call.argument<Number>("versionCode")?.toLong()
                        val minimumSdk = call.argument<Int>("minimumSdk")
                        val architectures = call.argument<List<String>>("architectures")
                        val certificate = call.argument<String>("signingCertificateSha256")
                        val checksum = call.argument<String>("apkSha256")
                        if (apkPath == null || targetPackage == null || version == null || versionCode == null ||
                            minimumSdk == null || architectures.isNullOrEmpty() ||
                            certificate == null || checksum == null
                        ) {
                            result.error("INVALID_UPDATE", "The verified update details are incomplete.", null)
                        } else {
                            // Hashing, package inspection and session writes can take seconds.
                            Thread({
                                try {
                                    StudyShiftUpdateInstaller.validateAndOpen(
                                        this@MainActivity,
                                        apkPath,
                                        targetPackage,
                                        version,
                                        versionCode,
                                        minimumSdk,
                                        architectures,
                                        certificate,
                                        checksum,
                                    )
                                    runOnUiThread { result.success(true) }
                                } catch (error: SecurityException) {
                                    runOnUiThread { result.error("UPDATE_SECURITY_CHECK", error.message, null) }
                                } catch (error: IllegalArgumentException) {
                                    runOnUiThread { result.error("UPDATE_VALIDATION", error.message, null) }
                                } catch (error: ActivityNotFoundException) {
                                    runOnUiThread { result.error("INSTALLER_UNAVAILABLE", "Android could not open its package installer.", null) }
                                } catch (error: Exception) {
                                    runOnUiThread { result.error("UPDATE_FAILED", error.message, null) }
                                }
                            }, "StudyShift-install").start()
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/website")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openStudyShiftUrl" -> {
                        val value = call.argument<String>("url")
                        if (!StudyShiftWebsitePolicy.isAllowed(value)) {
                            result.success(false)
                        } else {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(value)))
                                result.success(true)
                            } catch (_: ActivityNotFoundException) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/time_zone")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "localIanaTimeZone" -> result.success(ZoneId.systemDefault().id)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/launcher_icon")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "syncStartupAppearance" -> {
                        val preferences = getSharedPreferences("startup_appearance", MODE_PRIVATE)
                        preferences.edit().apply {
                            call.argument<String>("theme")?.let { putString("theme", it) }
                                ?: remove("theme")
                            call.argument<String>("accentTheme")?.let { putString("accentTheme", it) }
                                ?: remove("accentTheme")
                        }.apply()
                        applySplashScreenTheme()
                        applyLauncherIconAfterLeaving = true
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/settings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "notificationDiagnostics" -> {
                        val notificationManager = systemStatus {
                            getSystemService(NotificationManager::class.java)
                        }
                        // Missing service and absent channel have different meanings.
                        val reminderChannel = systemStatus {
                            notificationManager?.let { manager ->
                                val channel = manager.getNotificationChannel("schedule_reminders")
                                (channel != null) to channel?.let {
                                    it.importance != NotificationManager.IMPORTANCE_NONE
                                }
                            }
                        }
                        val exactAlarmsAllowed = systemStatus {
                            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                                true
                            } else {
                                getSystemService(AlarmManager::class.java)
                                    ?.canScheduleExactAlarms()
                            }
                        }
                        result.success(
                            mapOf(
                                "notificationsEnabled" to systemStatus {
                                    notificationManager?.areNotificationsEnabled()
                                },
                                "reminderChannelExists" to reminderChannel?.first,
                                "reminderChannelEnabled" to reminderChannel?.second,
                                "exactAlarmsAllowed" to exactAlarmsAllowed,
                                // Local diagnostics only. Reading availability never
                                // requests a fix, device coordinates or new access.
                                "backgroundRestricted" to systemStatus {
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                        getSystemService(android.app.ActivityManager::class.java)
                                            ?.isBackgroundRestricted
                                    } else null
                                },
                                "powerSaveMode" to systemStatus {
                                    getSystemService(android.os.PowerManager::class.java)?.isPowerSaveMode
                                },
                                "locationEnabled" to systemStatus {
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                        getSystemService(LocationManager::class.java)?.isLocationEnabled
                                    } else null
                                },
                                "approximateLocationAllowed" to systemStatus {
                                    checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
                                        PackageManager.PERMISSION_GRANTED
                                },
                            ),
                        )
                    }
                    "openNotificationSettings" -> {
                        val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                            putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                    "openExactAlarmSettings" -> {
                        val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                            data = Uri.parse("package:$packageName")
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                    "wasNotificationPermissionRequested" -> {
                        result.success(
                            getSharedPreferences("studyshift_permissions", MODE_PRIVATE)
                                .getBoolean("notification_permission_requested", false)
                        )
                    }
                    "recordNotificationPermissionRequest" -> {
                        getSharedPreferences("studyshift_permissions", MODE_PRIVATE)
                            .edit()
                            .putBoolean("notification_permission_requested", true)
                            .apply()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/security")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecureScreen" -> {
                        val enabled = call.arguments as? Boolean
                        if (enabled == null) {
                            result.error("invalid_argument", "Expected a boolean value.", null)
                        } else {
                            val saved = getSharedPreferences(
                                SECURITY_PREFERENCES,
                                MODE_PRIVATE,
                            ).edit().putBoolean(SECURE_SCREEN_ENABLED, enabled).commit()
                            if (!saved) {
                                result.error("save_failed", "Could not save screen privacy setting.", null)
                            } else {
                                applyStoredScreenPrivacy()
                                result.success(true)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/app_state_reset")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "clearAppOwnedState" -> {
                        val importPreferences = getSharedPreferences(
                            "studyshift_import_draft",
                            MODE_PRIVATE,
                        )
                        val importDraftUris = listOfNotNull(
                            draftSourceUri(importPreferences.getString("draft_v1", null)),
                            importPreferences.getString("pending_source_uri", null)
                                ?.let(Uri::parse),
                        ).distinct()
                        val resetResult = AppOwnedPreferenceReset.clearPreferenceFiles(
                            snapshot = { name ->
                                getSharedPreferences(name, MODE_PRIVATE).all.mapValues { (_, value) ->
                                    if (value is Set<*>) value.toSet() else value
                                }
                            },
                            clear = { name ->
                                getSharedPreferences(name, MODE_PRIVATE).edit().clear().commit()
                            },
                            restore = { name, values ->
                                val editor = getSharedPreferences(name, MODE_PRIVATE).edit().clear()
                                for ((key, value) in values) {
                                    when (value) {
                                        is String -> editor.putString(key, value)
                                        is Boolean -> editor.putBoolean(key, value)
                                        is Int -> editor.putInt(key, value)
                                        is Long -> editor.putLong(key, value)
                                        is Float -> editor.putFloat(key, value)
                                        is Set<*> -> editor.putStringSet(
                                            key,
                                            value.filterIsInstance<String>().toMutableSet(),
                                        )
                                        else -> throw IllegalStateException(
                                            "Unsupported value in StudyShift preference file: $key",
                                        )
                                    }
                                }
                                editor.commit()
                            },
                        )
                        if (resetResult == AppOwnedPreferenceResetResult.CLEARED) {
                            importDraftUris.forEach(::releasePersistedImportUri)
                            // Keep launcher placements, but clear their saved
                            // StudyShift style/filter configuration and render
                            // the empty state immediately.
                            ScheduleWidgetRefreshScheduler.cancel(this)
                            ScheduleWidgetRefreshScheduler.refreshAndReschedule(this)
                        }
                        when (resetResult) {
                            AppOwnedPreferenceResetResult.CLEARED -> result.success(true)
                            AppOwnedPreferenceResetResult.FAILED_AND_RESTORED -> result.success(false)
                            AppOwnedPreferenceResetResult.RESTORE_FAILED -> result.error(
                                "reset_rollback_failed",
                                "StudyShift could not restore its settings after reset failed.",
                                null,
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/location")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openAppSettings" -> {
                        val intent = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null),
                        )
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        } catch (_: SecurityException) {
                            result.success(false)
                        }
                    }
                    "getApproximateLocation" -> requestApproximateLocation(result)
                    "requestFollowPermission" -> requestApproximateLocation(result, permissionOnly = true)
                    "getForegroundLocation" -> {
                        val error = foregroundWeatherError(weatherFixes.resumed) {
                            checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
                        }
                        if (error != null) {
                            result.error(error, "Foreground location unavailable.", null)
                        } else {
                            resolveApproximateLocation(result, following = true)
                        }
                    }
                    "hasApproximateLocationPermission" -> result.success(
                        checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
                            PackageManager.PERMISSION_GRANTED
                    )
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/widget_snapshot")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveSnapshot" -> {
                        val snapshot = call.arguments as? String
                        if (snapshot == null || snapshot.length > 64_000 || !isPublishableWidgetSnapshot(snapshot)) {
                            result.error("invalid_snapshot", "Snapshot is missing, incomplete or too large.", null)
                        } else {
                            val saved = getSharedPreferences("shift_study_widget", MODE_PRIVATE)
                                .edit()
                                .putString("schedule_snapshot_v1", snapshot)
                                .commit()
                            if (saved) {
                                if (ScheduleWidgetRefreshScheduler.refreshAndReschedule(this)) {
                                    result.success(true)
                                } else {
                                    result.error(
                                        "widget_refresh_failed",
                                        "Widget data saved. Android could not complete the refresh.",
                                        null,
                                    )
                                }
                            }
                            else result.error("snapshot_write_failed", "Could not persist widget data.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/widget_profiles")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "exportProfiles" -> result.success(
                        WidgetConfigurationProfileStore.exported(this).map { it.toMap() },
                    )
                    "savedProfiles" -> result.success(
                        WidgetConfigurationProfileStore.load(this).map { it.toMap() },
                    )
                    "restoreProfiles" -> {
                        val profiles = WidgetConfigurationProfileStore.decodeArgument(
                            call.argument<Any>("profiles"),
                        )
                        if (profiles == null) {
                            result.error("invalid_widget_profiles", "Widget setups in this backup are invalid.", null)
                        } else {
                            result.success(
                                WidgetConfigurationProfileStore.store(
                                    this,
                                    profiles,
                                    call.argument<Boolean>("replace") == true,
                                ),
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/widget")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "instanceCount" -> {
                        val manager = AppWidgetManager.getInstance(this)
                        result.success(ScheduleWidgetProvider.widgetProviders.sumOf { provider ->
                            manager.getAppWidgetIds(ComponentName(this, provider)).size
                        })
                    }
                    "activeInstances" -> {
                        val manager = AppWidgetManager.getInstance(this)
                        val preferences = getSharedPreferences(
                            ScheduleWidgetConfigureActivity.PREFERENCES,
                            MODE_PRIVATE,
                        )
                        val instances = ScheduleWidgetProvider.widgetProviders.flatMap { provider ->
                            val providerKey = WidgetConfigurationProfileStore.providerKey(provider.name)
                                ?: return@flatMap emptyList<Map<String, Any>>()
                            manager.getAppWidgetIds(ComponentName(this, provider)).map { widgetId ->
                                mapOf(
                                    "id" to widgetId,
                                    "provider" to providerKey,
                                    "type" to widgetTypeForProvider(
                                        provider.name,
                                        preferences.getInt(
                                            ScheduleWidgetConfigureActivity.typeKey(widgetId),
                                            ScheduleWidgetProvider.defaultType(provider.name),
                                        ),
                                    ),
                                    "content" to widgetContentForProvider(
                                        provider.name,
                                        preferences.getInt(
                                            ScheduleWidgetConfigureActivity.contentKey(widgetId),
                                            ScheduleWidgetConfigureActivity.CONTENT_ALL,
                                        ),
                                    ),
                                    "appearance" to preferences.getInt(
                                        ScheduleWidgetConfigureActivity.appearanceKey(widgetId),
                                        ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM,
                                    ),
                                    "background" to preferences.getInt(
                                        ScheduleWidgetConfigureActivity.backgroundKey(widgetId),
                                        WidgetBackgroundPreset.THEME,
                                    ),
                                    "opacity" to preferences.getInt(
                                        ScheduleWidgetConfigureActivity.backgroundOpacityKey(widgetId),
                                        ScheduleWidgetConfigureActivity.DEFAULT_WIDGET_BACKGROUND_OPACITY,
                                    ),
                                )
                            }
                        }
                        result.success(instances)
                    }
                    "configureInstance" -> {
                        val widgetId = call.argument<Int>("id")
                        val manager = AppWidgetManager.getInstance(this)
                        val provider = widgetId?.let(manager::getAppWidgetInfo)?.provider
                        val providerKey = provider?.let {
                            WidgetConfigurationProfileStore.providerKey(it.className)
                        }
                        if (widgetId == null || provider == null ||
                            provider.packageName != packageName || providerKey == null ||
                            widgetId !in manager.getAppWidgetIds(provider)
                        ) {
                            result.error("widget_not_found", "That StudyShift widget is no longer on the Home screen.", null)
                        } else {
                            startActivity(
                                Intent(this, ScheduleWidgetConfigureActivity::class.java).apply {
                                    action = AppWidgetManager.ACTION_APPWIDGET_CONFIGURE
                                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                                },
                            )
                            result.success(true)
                        }
                    }
                    "requestPin" -> {
                        val target = try {
                            WidgetPinProvider.target(packageName, call.argument<String>("family").orEmpty())
                        } catch (_: IllegalArgumentException) {
                            result.error("invalid_widget_family", "Choose a supported StudyShift widget layout.", null)
                            return@setMethodCallHandler
                        }
                        val provider = Class.forName(target.className)
                            .asSubclass(ScheduleWidgetProvider::class.java)
                        val manager = AppWidgetManager.getInstance(this)
                        val requested = manager.isRequestPinAppWidgetSupported &&
                            manager.requestPinAppWidget(ComponentName(target.packageName, provider.name), null, null)
                        result.success(requested)
                    }
                    "initialDestination" -> {
                        result.success(intent.getStringExtra(EXTRA_SCHEDULE_DESTINATION))
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/backup")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveBackup" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName") ?: "shift-study.ssbackup"
                        if (bytes == null || bytes.isEmpty() || bytes.size > MAX_BACKUP_BYTES) {
                            result.error("invalid_backup", "Backup file is empty or too large.", null)
                        } else {
                            openBackupPicker(
                                result = result,
                                requestCode = SAVE_BACKUP_REQUEST,
                                bytes = bytes,
                                fileName = fileName,
                            )
                        }
                    }
                    "consumeBackupSaveOutcome" -> result.success(
                        runCatching { pendingBackupSaveStore.consumeOutcome() }.getOrNull(),
                    )
                    "openBackup" -> openBackupPicker(
                        result = result,
                        requestCode = OPEN_BACKUP_REQUEST,
                    )
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/import")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openImport" -> {
                        offeredTableSource = null
                        pendingImportOcrUri = null
                        pendingImportOcrName = null
                        openDocumentPicker(
                            result = result,
                            requestCode = OPEN_UNIFIED_IMPORT_REQUEST,
                            mimeType = "*/*",
                            mimeTypes = arrayOf(
                                "text/calendar",
                                "text/csv",
                                "text/comma-separated-values",
                                "application/csv",
                                "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                                "application/pdf",
                                "image/*",
                                "text/plain",
                                "application/octet-stream",
                            ),
                        )
                    }
                    "extractSelectedOcr" -> {
                        val uri = pendingImportOcrUri
                        val name = pendingImportOcrName
                        pendingImportOcrUri = null
                        pendingImportOcrName = null
                        if (uri == null || name == null) {
                            result.error("import_file_missing", "Select the document again to read it.", null)
                        } else {
                            extractScheduleInOcrProcess(
                                uri,
                                name,
                                result,
                                rosterTable = true,
                                forceVisualVerification =
                                    call.argument<Boolean>("forceVisualVerification") == true,
                            )
                        }
                    }
                    "discardSelectedOcr" -> {
                        pendingImportOcrUri = null
                        pendingImportOcrName = null
                        result.success(null)
                    }
                    "readDraftSource" -> {
                        val uriText = call.argument<String>("uri")
                        val uri = uriText?.let(Uri::parse)
                        val savedUri = draftSourceUri(
                            getSharedPreferences("studyshift_import_draft", MODE_PRIVATE)
                                .getString("draft_v1", null),
                        )
                        val granted = uri != null && uri == savedUri &&
                            contentResolver.persistedUriPermissions.any {
                                it.uri == uri && it.isReadPermission
                            }
                        if (!granted) {
                            result.error(
                                "import_source_unavailable",
                                "The selected file is no longer available.",
                                null,
                            )
                        } else {
                            try {
                                result.success(
                                    mapOf(
                                        "name" to documentName(uri),
                                        "bytes" to readDocument(uri, MAX_CALENDAR_BYTES),
                                    ),
                                )
                            } catch (_: Exception) {
                                result.error(
                                    "import_source_unavailable",
                                    "The selected file is no longer available.",
                                    null,
                                )
                            }
                        }
                    }
                    "openCalendar" -> openDocumentPicker(
                        result = result,
                        requestCode = OPEN_CALENDAR_REQUEST,
                        mimeType = "*/*",
                        mimeTypes = arrayOf(
                            "text/calendar",
                            "text/csv",
                            "text/comma-separated-values",
                            "application/csv",
                            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                            "text/plain",
                            "application/octet-stream",
                        ),
                    )
                    "openOcrImport" -> openDocumentPicker(
                        result = result,
                        requestCode = if (call.argument<Boolean>("rosterTable") == true) {
                            OPEN_ROSTER_TABLE_REQUEST
                        } else {
                            OPEN_OCR_IMPORT_REQUEST
                        },
                        mimeType = "*/*",
                        mimeTypes = arrayOf("application/pdf", "image/*"),
                    )
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/import_draft")
            .setMethodCallHandler { call, result ->
                val draftPreferences = getSharedPreferences("studyshift_import_draft", MODE_PRIVATE)
                when (call.method) {
                    "load" -> {
                        val encoded = draftPreferences.getString("draft_v1", null)
                        val savedUri = draftSourceUri(encoded)
                        val pendingUri = draftPreferences.getString("pending_source_uri", null)
                            ?.let(Uri::parse)
                        if (pendingUri != null && draftPreferences.edit()
                                .remove("pending_source_uri").commit() && pendingUri != savedUri) {
                            releasePersistedImportUri(pendingUri)
                        }
                        result.success(encoded)
                    }
                    "save" -> {
                        val encoded = call.arguments as? String
                        if (encoded.isNullOrEmpty() || encoded.toByteArray(Charsets.UTF_8).size > 2 * 1024 * 1024) {
                            result.success(false)
                        } else {
                            val previous = draftPreferences.getString("draft_v1", null)
                            val previousUri = draftSourceUri(previous)
                            val newUri = draftSourceUri(encoded)
                            val saved = commitImportDraft(
                                previous = previousUri,
                                next = newUri,
                                offered = offeredTableSource,
                                retain = { uri ->
                                    // Record the in-flight grant before acquiring it so a
                                    // process interruption can be recovered on draft load.
                                    draftPreferences.edit().putString("pending_source_uri", uri.toString()).commit() &&
                                        runCatching {
                                            contentResolver.takePersistableUriPermission(
                                                uri,
                                                Intent.FLAG_GRANT_READ_URI_PERMISSION,
                                            )
                                        }.isSuccess
                                },
                                commit = {
                                    val written = draftPreferences.edit()
                                        .putString("draft_v1", encoded)
                                        .remove("pending_source_uri")
                                        .commit()
                                    if (!written) {
                                        // A failed disk write can still change the in-memory view.
                                        draftPreferences.edit().putString("draft_v1", previous).commit()
                                    }
                                    written
                                },
                                release = ::releasePersistedImportUri,
                            )
                            result.success(saved)
                        }
                    }
                    "clear" -> {
                        val sourceUri = draftSourceUri(
                            draftPreferences.getString("draft_v1", null),
                        )
                        val pendingUri = draftPreferences.getString("pending_source_uri", null)
                            ?.let(Uri::parse)
                        val cleared = draftPreferences.edit().clear().commit()
                        if (cleared) {
                            listOfNotNull(sourceUri, pendingUri).distinct()
                                .forEach(::releasePersistedImportUri)
                        }
                        result.success(cleared)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/export")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveCalendar" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null || bytes.isEmpty() || bytes.size > MAX_CALENDAR_BYTES) {
                            result.error("invalid_calendar", "Calendar file is empty or too large.", null)
                        } else {
                            openDocumentPicker(
                                result = result,
                                requestCode = SAVE_CALENDAR_REQUEST,
                                mimeType = "text/calendar",
                                bytes = bytes,
                                fileName = call.argument<String>("fileName") ?: "shift-study.ics",
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/device_calendar")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openEventDraft" -> {
                        val title = call.argument<String>("title")?.trim()
                        val startMillis = call.argument<Number>("startMillis")?.toLong()
                        val endMillis = call.argument<Number>("endMillis")?.toLong()
                        val allDay = call.argument<Boolean>("allDay") ?: false
                        if (title.isNullOrEmpty() || title.length > 512 ||
                            startMillis == null || endMillis == null || endMillis <= startMillis
                        ) {
                            result.error(
                                "invalid_calendar_event",
                                "Calendar draft details are incomplete or invalid.",
                                null,
                            )
                        } else {
                            val intent = Intent(Intent.ACTION_INSERT).apply {
                                data = CalendarContract.Events.CONTENT_URI
                                putExtra(CalendarContract.Events.TITLE, title)
                                putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, startMillis)
                                putExtra(CalendarContract.EXTRA_EVENT_END_TIME, endMillis)
                                putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, allDay)
                                call.argument<String>("location")?.trim()?.takeIf(String::isNotEmpty)
                                    ?.let { putExtra(CalendarContract.Events.EVENT_LOCATION, it) }
                                call.argument<String>("description")?.trim()?.takeIf(String::isNotEmpty)
                                    ?.let { putExtra(CalendarContract.Events.DESCRIPTION, it) }
                            }
                            try {
                                startActivity(intent)
                                result.success(true)
                            } catch (_: ActivityNotFoundException) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shiftstudy/clock_alarm")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openAlarm" -> {
                        val startMillis = call.argument<Number>("eventStartMillis")?.toLong()
                        val label = call.argument<String>("label")?.trim()
                        if (startMillis == null || label.isNullOrEmpty() || label.length > 512) {
                            result.error(
                                "invalid_alarm_draft",
                                "A clock alarm needs a valid time and label.",
                                null,
                            )
                        } else {
                            val localTime = Instant.ofEpochMilli(startMillis)
                                .atZone(ZoneId.systemDefault())
                            val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                                putExtra(AlarmClock.EXTRA_HOUR, localTime.hour)
                                putExtra(AlarmClock.EXTRA_MINUTES, localTime.minute)
                                putExtra(AlarmClock.EXTRA_MESSAGE, label)
                            }
                            try {
                                // Keep the receiving Clock app's confirmation UI visible.
                                startActivity(intent)
                                result.success(true)
                            } catch (_: ActivityNotFoundException) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // An unavailable OEM service must not hide the remaining diagnostic rows.
    private fun <T> systemStatus(read: () -> T?): T? = try {
        read()
    } catch (_: RuntimeException) {
        null
    }

    private fun requestApproximateLocation(result: MethodChannel.Result, permissionOnly: Boolean = false) {
        if (pendingLocationResult != null) {
            result.error("location_request_in_progress", "A location request is already running.", null)
            return
        }
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            pendingLocationResult = result
            requestPermissions(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), if (permissionOnly) followPermissionCode else locationRequestCode)
            return
        }
        if (permissionOnly) result.success(null) else resolveApproximateLocation(result)
    }

    @Deprecated("Use the Android permission result APIs")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != locationRequestCode && requestCode != followPermissionCode) return
        val result = pendingLocationResult ?: return
        pendingLocationResult = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            if (requestCode == followPermissionCode) result.success(null) else resolveApproximateLocation(result)
        } else {
            result.error("location_permission_denied", "Approximate location permission was denied.", null)
        }
    }

    private fun resolveApproximateLocation(result: MethodChannel.Result, following: Boolean = false) {
        weatherFixes.start(following, onError = { code ->
            val message = when (code) {
                "location_permission_denied" -> "Approximate location permission was denied."
                "location_disabled" -> "Location is off on this device."
                "location_timeout" -> "Could not get a location fix. Choose a place manually."
                "location_interrupted" -> "Location check interrupted."
                else -> "A location fix is unavailable. Choose a place manually."
            }
            result.error(code, message, null)
        }) { request ->
            beginLocationLookup(request, result)
        }
    }

    @Suppress("MissingPermission")
    private fun beginLocationLookup(request: WeatherFixRequest, result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            request.fail("location_permission_denied")
            return
        }
        val manager = getSystemService(LOCATION_SERVICE) as LocationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && !manager.isLocationEnabled) {
            request.fail("location_disabled")
            return
        }
        val providers = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                add(LocationManager.FUSED_PROVIDER)
            }
            add(LocationManager.NETWORK_PROVIDER)
            add(LocationManager.GPS_PROVIDER)
            add(LocationManager.PASSIVE_PROVIDER)
        }
        val provider = try {
            providers.firstOrNull { candidate ->
                try {
                    manager.isProviderEnabled(candidate)
                } catch (_: IllegalArgumentException) {
                    false
                }
            }
        } catch (_: SecurityException) {
            request.fail("location_permission_denied")
            return
        }
        if (provider == null) {
            request.fail()
            return
        }

        fun permitted() = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

        fun validCoordinates(location: Location) =
            validWeatherCoordinates(location.latitude, location.longitude)

        fun respond(location: Location?, anotherPending: Boolean = false) {
            if (!permitted()) {
                request.fail("location_permission_denied")
                return
            }
            if (location == null || !validCoordinates(location) ||
                !isFreshWeatherFix(location.elapsedRealtimeNanos, android.os.SystemClock.elapsedRealtimeNanos())
            ) {
                request.unavailable(anotherPending)
            } else {
                if (!request.takeFix()) return
                resolveApproximateAreaName(location) { areaName ->
                    if (!permitted()) {
                        request.fail("location_permission_denied")
                        return@resolveApproximateAreaName
                    }
                    val response = mutableMapOf<String, Any>(
                        "latitude" to location.latitude,
                        "longitude" to location.longitude,
                        "capturedAt" to location.time,
                    )
                    if (areaName != null) {
                        response["areaName"] = areaName.name
                        response["areaLabel"] = areaName.label
                    }
                    weatherFixes.finish(request) {
                        result.success(response)
                    }
                }
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Approximate fixes can be rate-limited. Reuse only a still-current
            // OS fix under the same permission, age and foreground rules.
            fun recentFix(): Location? {
                if (!weatherFixes.resumed || !permitted()) return null
                val fixes = providers.mapNotNull { name ->
                    try {
                        if (manager.isProviderEnabled(name)) manager.getLastKnownLocation(name) else null
                    } catch (_: IllegalArgumentException) {
                        null
                    } catch (_: SecurityException) {
                        null
                    }
                }
                return freshestWeatherFix(
                    fixes, android.os.SystemClock.elapsedRealtimeNanos(), ::validCoordinates,
                ) { it.elapsedRealtimeNanos }
            }

            // All callbacks run on the main thread. A slow primary may still
            // return a valid fix while the second provider is trying.
            val pending = mutableSetOf<android.os.CancellationSignal>()
            fun query(name: String) {
                val signal = android.os.CancellationSignal()
                pending.add(signal)
                try {
                    manager.getCurrentLocation(name, signal, mainExecutor) { location ->
                        if (pending.remove(signal)) respond(location, pending.isNotEmpty())
                    }
                } catch (_: IllegalArgumentException) {
                    pending.remove(signal)
                    request.unavailable(pending.isNotEmpty())
                }
            }
            fun networkEnabled(): Boolean {
                if (!permitted()) throw SecurityException()
                return weatherFixes.resumed && manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }

            val timeout = Runnable {
                val cached = recentFix()
                if (cached != null) {
                    respond(cached)
                } else {
                    // Access can change while the provider is still waiting.
                    request.fail(foregroundWeatherError(weatherFixes.resumed, ::permitted) ?: "location_timeout")
                }
            }
            val slowFix = Runnable { request.onSlowFix(::networkEnabled) }
            val fallback: (() -> Unit)? = if (
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                provider == LocationManager.FUSED_PROVIDER
            ) {
                {
                    if (networkEnabled()) {
                        query(LocationManager.NETWORK_PROVIDER)
                    } else if (pending.isEmpty()) {
                        request.fail()
                    }
                }
            } else null
            request.start(
                stop = {
                    locationHandler.removeCallbacks(timeout)
                    locationHandler.removeCallbacks(slowFix)
                    val signals = pending.toList()
                    pending.clear()
                    for (signal in signals) signal.cancel()
                },
                fallback = fallback,
            ) {
                val cached = recentFix()
                if (cached != null) {
                    respond(cached)
                    return@start
                }
                // Both providers share a single twelve-second deadline.
                locationHandler.postDelayed(timeout, WeatherFixRequest.TIMEOUT_MS)
                if (fallback != null) locationHandler.postDelayed(slowFix, WeatherFixRequest.NETWORK_START_MS)
                query(provider)
            }
            return
        }

        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                respond(location)
            }
        }
        request.start(stop = {
            locationHandler.removeCallbacksAndMessages(listener)
            manager.removeUpdates(listener)
        }) {
            locationHandler.postAtTime(
                { request.fail() },
                listener,
                android.os.SystemClock.uptimeMillis() + 10_000,
            )
            manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
        }
    }

    private fun resolveApproximateAreaName(
        location: Location,
        onResolved: (ResolvedAreaName?) -> Unit,
    ) {
        if (!Geocoder.isPresent()) {
            onResolved(null)
            return
        }

        val geocoder = Geocoder(this, Locale.getDefault())
        val completed = AtomicBoolean(false)
        val timeout = Runnable {
            if (completed.compareAndSet(false, true)) onResolved(null)
        }
        locationHandler.postDelayed(timeout, 4_000)

        fun finish(address: Address?) {
            locationHandler.post {
                if (!completed.compareAndSet(false, true)) return@post
                locationHandler.removeCallbacks(timeout)
                onResolved(
                    address?.let {
                        ApproximateAreaName.fromComponents(
                            locality = it.locality,
                            subAdministrativeArea = it.subAdminArea,
                            administrativeArea = it.adminArea,
                            countryName = it.countryName,
                        )
                    },
                )
            }
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                geocoder.getFromLocation(
                    location.latitude,
                    location.longitude,
                    1,
                    object : Geocoder.GeocodeListener {
                        override fun onGeocode(addresses: MutableList<Address>) {
                            finish(addresses.firstOrNull())
                        }

                        override fun onError(errorMessage: String?) {
                            finish(null)
                        }
                    },
                )
            } else {
                Thread(
                    {
                        @Suppress("DEPRECATION")
                        val address = runCatching {
                            geocoder.getFromLocation(
                                location.latitude,
                                location.longitude,
                                1,
                            )?.firstOrNull()
                        }.getOrNull()
                        finish(address)
                    },
                    "StudyShiftAreaLookup",
                ).start()
            }
        } catch (_: IOException) {
            finish(null)
        } catch (_: IllegalArgumentException) {
            finish(null)
        }
    }

    override fun onUserLeaveHint() {
        applyLauncherIconAfterLeaving = true
        super.onUserLeaveHint()
    }

    override fun onStop() {
        super.onStop()
        if (!applyLauncherIconAfterLeaving && !isFinishing) return
        applyLauncherIconAfterLeaving = false
        Handler(Looper.getMainLooper()).postDelayed({
            if (!hasWindowFocus()) {
                val requested = getSharedPreferences("startup_appearance", MODE_PRIVATE)
                    .getString("accentTheme", "studyShiftBlue") ?: "studyShiftBlue"
                val theme = getSharedPreferences("startup_appearance", MODE_PRIVATE)
                    .getString("theme", "system") ?: "system"
                if (activeLauncherAlias() != launcherAliasFor(requested, theme)) {
                    updateLauncherAlias(requested, theme)
                }
            }
        }, 350)
    }

    private fun launcherAliasFor(accentTheme: String, theme: String): String {
        val color = when (accentTheme) {
            "teal" -> "Teal"
            "violet" -> "Violet"
            "amber" -> "Amber"
            "red" -> "Red"
            else -> "Blue"
        }
        return when (theme) {
            "light" -> "Launcher${color}Light"
            "dark" -> "Launcher${color}Dark"
            else -> "Launcher$color"
        }
    }

    /** Keep Android's pre-Flutter splash in sync with the saved in-app appearance. */
    private fun applySplashScreenTheme() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return

        val preferences = getSharedPreferences("startup_appearance", MODE_PRIVATE)
        val color = when (preferences.getString("accentTheme", "studyShiftBlue")) {
            "teal" -> "Teal"
            "violet" -> "Violet"
            "amber" -> "Amber"
            "red" -> "Red"
            else -> "Blue"
        }
        val suffix = when (preferences.getString("theme", "system")) {
            "light" -> "Light"
            "dark" -> "Dark"
            else -> ""
        }
        val themeId = resources.getIdentifier(
            "LaunchTheme$color$suffix",
            "style",
            packageName,
        )
        if (themeId != 0) splashScreen.setSplashScreenTheme(themeId)
    }

    private val launcherAliases = listOf(
        "LauncherBlue", "LauncherTeal", "LauncherViolet", "LauncherAmber", "LauncherRed",
        "LauncherBlueLight", "LauncherTealLight", "LauncherVioletLight", "LauncherAmberLight", "LauncherRedLight",
        "LauncherBlueDark", "LauncherTealDark", "LauncherVioletDark", "LauncherAmberDark", "LauncherRedDark",
    )

    private fun activeLauncherAlias(): String? {
        return launcherAliases.firstOrNull { alias ->
            val component = ComponentName(
                this,
                launcherAliasClassName(MainActivity::class.java.name, alias),
            )
            val state = packageManager.getComponentEnabledSetting(component)
            state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                (alias == "LauncherBlue" && state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
        }
    }

    private fun updateLauncherAlias(accentTheme: String, theme: String) {
        val selected = launcherAliasFor(accentTheme, theme)
        val settings = launcherAliases.map { alias ->
            ComponentName(
                this,
                launcherAliasClassName(MainActivity::class.java.name, alias),
            ) to
                if (alias == selected) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.setComponentEnabledSettings(
                settings.map { (component, state) ->
                    PackageManager.ComponentEnabledSetting(
                        component,
                        state,
                        PackageManager.DONT_KILL_APP,
                    )
                },
            )
        } else {
            settings.forEach { (component, state) ->
                packageManager.setComponentEnabledSetting(
                    component,
                    state,
                    PackageManager.DONT_KILL_APP,
                )
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun openBackupPicker(
        result: MethodChannel.Result,
        requestCode: Int,
        bytes: ByteArray? = null,
        fileName: String? = null,
    ) {
        openDocumentPicker(
            result,
            requestCode,
            if (requestCode == SAVE_BACKUP_REQUEST) "application/octet-stream" else "*/*",
            bytes = bytes,
            fileName = fileName,
        )
    }

    @Suppress("DEPRECATION")
    private fun openDocumentPicker(
        result: MethodChannel.Result,
        requestCode: Int,
        mimeType: String,
        mimeTypes: Array<String>? = null,
        bytes: ByteArray? = null,
        fileName: String? = null,
    ) {
        val prepareBackup: (() -> Unit)? = if (requestCode == SAVE_BACKUP_REQUEST) {
            { pendingBackupSaveStore.begin(requireNotNull(bytes), requireNotNull(fileName)) }
        } else null
        val accepted = try {
            PendingBackupSaveResultHolder.tryBeginPicker(pendingPicker?.reply, result, prepareBackup)
        } catch (_: Exception) {
            runCatching { pendingBackupSaveStore.clear() }
            result.error(
                "backup_save_prepare_failed",
                "Could not prepare the encrypted backup for Android.",
                null,
            )
            return
        }
        if (!accepted) {
            result.error("document_busy", "A document picker is already open.", null)
            return
        }
        pendingPicker = PendingDocumentPicker(requestCode, result, bytes)
        val intent = Intent(
            if (requestCode == SAVE_BACKUP_REQUEST || requestCode == SAVE_CALENDAR_REQUEST) Intent.ACTION_CREATE_DOCUMENT
            else Intent.ACTION_OPEN_DOCUMENT,
        ).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            if (mimeTypes != null) putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes)
            if (requestCode == SAVE_BACKUP_REQUEST || requestCode == SAVE_CALENDAR_REQUEST) {
                putExtra(
                    Intent.EXTRA_TITLE,
                    fileName ?: if (requestCode == SAVE_CALENDAR_REQUEST) "shift-study.ics" else "shift-study.ssbackup",
                )
            }
            if (requestCode == SAVE_BACKUP_REQUEST) {
                putExtra(
                    DocumentsContract.EXTRA_INITIAL_URI,
                    Uri.parse(backupSaveInitialUri()),
                )
            }
        }
        try {
            startActivityForResult(intent, requestCode)
        } catch (_: Exception) {
            pendingPicker = null
            if (requestCode == SAVE_BACKUP_REQUEST) {
                PendingBackupSaveResultHolder.clear()
                runCatching { pendingBackupSaveStore.clear() }
            }
            result.error("backup_picker_unavailable", "Android could not open a document picker.", null)
        }
    }

    @Deprecated("The Storage Access Framework returns this user-selected document URI")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SAVE_BACKUP_REQUEST &&
            requestCode != SAVE_CALENDAR_REQUEST &&
            requestCode != OPEN_BACKUP_REQUEST &&
            requestCode != OPEN_CALENDAR_REQUEST &&
            requestCode != OPEN_UNIFIED_IMPORT_REQUEST &&
            requestCode != OPEN_OCR_IMPORT_REQUEST &&
            requestCode != OPEN_ROSTER_TABLE_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val completed = PendingBackupSaveResultHolder.completePicker(pendingPicker, requestCode, SAVE_BACKUP_REQUEST)
        if (completed == null) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        pendingPicker = null
        val activeBackupResult = completed.reply
        val hasPendingResult = activeBackupResult != null
        val pending = activeBackupResult ?: object : MethodChannel.Result {
            override fun success(result: Any?) = Unit
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = Unit
            override fun notImplemented() = Unit
        }
        val bytes = completed.bytes
        if (resultCode != RESULT_OK) {
            if (requestCode == OPEN_UNIFIED_IMPORT_REQUEST) {
                pendingImportOcrUri = null
                pendingImportOcrName = null
            }
            if (requestCode == SAVE_BACKUP_REQUEST) {
                runCatching { pendingBackupSaveStore.finish("cancelled") }
                if (hasPendingResult) {
                    pending.success(false)
                    runCatching { pendingBackupSaveStore.clear() }
                }
            } else {
                pending.success(if (requestCode == SAVE_CALENDAR_REQUEST) false else null)
            }
            return
        }
        val uri: Uri? = data?.data
        if (uri == null) {
            if (requestCode == SAVE_BACKUP_REQUEST) {
                runCatching { pendingBackupSaveStore.finish("failed") }
                if (hasPendingResult) {
                    pending.error("backup_uri_missing", "The selected backup file is unavailable.", null)
                    runCatching { pendingBackupSaveStore.clear() }
                }
            } else {
                pending.error("backup_uri_missing", "The selected backup file is unavailable.", null)
            }
            return
        }
        try {
            if (requestCode == SAVE_BACKUP_REQUEST) {
                val content = pendingBackupSaveStore.readPending()?.bytes
                    ?: throw IOException("Encrypted backup data is unavailable.")
                contentResolver.openOutputStream(uri, "w")?.use { output ->
                    output.write(content)
                    output.flush()
                } ?: throw IOException("Could not write to the selected location.")
                pendingBackupSaveStore.finish("saved")
                if (hasPendingResult) {
                    pending.success(true)
                    pendingBackupSaveStore.clear()
                }
            } else if (requestCode == SAVE_CALENDAR_REQUEST) {
                val content = bytes ?: throw IOException("Backup data is unavailable.")
                contentResolver.openOutputStream(uri, "w")?.use { output ->
                    output.write(content)
                    output.flush()
                } ?: throw IOException("Could not write to the selected location.")
                pending.success(true)
            } else if (requestCode == OPEN_UNIFIED_IMPORT_REQUEST) {
                val name = documentName(uri)
                val extension = name.substringAfterLast('.', "").lowercase()
                when (extension) {
                    "ics" -> pending.success(
                        mapOf("name" to name, "bytes" to readDocument(uri, MAX_CALENDAR_BYTES)),
                    )
                    "csv", "xlsx" -> pending.success(
                        mapOf(
                            "name" to name,
                            "bytes" to readDocument(uri, MAX_CALENDAR_BYTES),
                            "sourceUri" to offerTableSource(data, uri),
                        ),
                    )
                    "pdf" -> {
                        checkOcrDocumentSize(uri)
                        pendingImportOcrUri = uri
                        pendingImportOcrName = name
                        pending.success(
                            mapOf(
                                "name" to name,
                                "bytes" to readDocument(uri, MAX_OCR_FILE_BYTES),
                            ),
                        )
                    }
                    "png", "jpg", "jpeg", "webp", "bmp" -> {
                        checkOcrDocumentSize(uri)
                        pendingImportOcrUri = uri
                        pendingImportOcrName = name
                        pending.success(mapOf("name" to name, "requiresOcr" to true))
                    }
                    else -> pending.error(
                        "unsupported_import_file",
                        "Choose an ICS, CSV, XLSX, PDF, PNG, JPG, WebP, or BMP file.",
                        null,
                    )
                }
            } else if (requestCode == OPEN_OCR_IMPORT_REQUEST || requestCode == OPEN_ROSTER_TABLE_REQUEST) {
                val name = documentName(uri)
                val extension = name.substringAfterLast('.', "").lowercase()
                if (extension !in setOf("pdf", "png", "jpg", "jpeg", "webp", "bmp")) {
                    pending.error("unsupported_ocr_file", "Choose a PDF or a PNG, JPG, WebP or BMP image.", null)
                    return
                }
                checkOcrDocumentSize(uri)
                extractScheduleInOcrProcess(
                    uri,
                    name,
                    pending,
                    rosterTable = requestCode == OPEN_ROSTER_TABLE_REQUEST,
                )
            } else if (requestCode == OPEN_CALENDAR_REQUEST) {
                pending.success(
                    mapOf(
                        "name" to documentName(uri),
                        "bytes" to readDocument(uri, MAX_CALENDAR_BYTES),
                    ),
                )
            } else {
                pending.success(readDocument(uri, MAX_BACKUP_BYTES))
            }
        } catch (error: Exception) {
            if (requestCode == SAVE_BACKUP_REQUEST) {
                runCatching { pendingBackupSaveStore.finish("failed") }
                if (hasPendingResult) {
                    pending.error("document_file_error", "Could not write the encrypted backup.", null)
                    runCatching { pendingBackupSaveStore.clear() }
                }
            } else {
                pending.error("document_file_error", "Could not read or write the selected file.", null)
            }
        }
    }

    private fun extractScheduleInOcrProcess(
        uri: Uri,
        name: String,
        pending: MethodChannel.Result,
        rosterTable: Boolean,
        forceVisualVerification: Boolean = false,
    ) {
        var connection: ServiceConnection? = null
        var finished = false
        val handler = Handler(Looper.getMainLooper())
        var reading: ParcelFileDescriptor? = null
        fun finish(block: () -> Unit) {
            if (finished) return
            finished = true
            handler.removeCallbacksAndMessages(null)
            reading?.let { runCatching { it.close() } }
            connection?.let { runCatching { unbindService(it) } }
            block()
        }
        fun transferFailed() = finish {
            pending.error(
                ScheduleOcrService.ERROR_OCR_FAILED,
                "Could not finish reading this document. Try again or choose a smaller PDF.",
                null,
            )
        }

        // Backstop a lost service response. A late reply must close its own
        // descriptor and must never complete a second request.
        handler.postDelayed({ transferFailed() }, 180_000L)
        val client = Messenger(
            Handler(Looper.getMainLooper()) { response ->
                if (response.what != ScheduleOcrService.MESSAGE_RESULT) return@Handler true
                @Suppress("DEPRECATION")
                val pipe = response.data.getParcelable<ParcelFileDescriptor>(ScheduleOcrService.KEY_PAYLOAD)
                if (finished) {
                    pipe?.close()
                    return@Handler true
                }
                if (pipe == null) {
                    finish {
                        pending.error(
                            response.data.getString(ScheduleOcrService.KEY_ERROR_CODE)
                                ?: ScheduleOcrService.ERROR_OCR_FAILED,
                            response.data.getString(ScheduleOcrService.KEY_ERROR)
                                ?: "Could not finish reading this document. Try again.",
                            null,
                        )
                    }
                    return@Handler true
                }
                val extractionId = response.data.getString(ScheduleOcrService.KEY_EXTRACTION_ID)
                val incomplete = response.data.getBoolean(
                    ScheduleOcrService.KEY_VISUAL_VERIFICATION_INCOMPLETE,
                )
                reading = pipe
                Thread({
                    try {
                        val (text, tokens) = ParcelFileDescriptor.AutoCloseInputStream(pipe).use(::readOcrPayload)
                        handler.post {
                            finish {
                                pending.success(
                                    mapOf(
                                        "name" to name,
                                        "text" to text,
                                        "tokens" to tokens,
                                        "extractionId" to extractionId,
                                        "visualVerificationIncomplete" to incomplete,
                                    ),
                                )
                            }
                        }
                    } catch (_: Exception) {
                        handler.post { transferFailed() }
                    }
                }, "studyshift-ocr-result").start()
                true
            },
        )

        val serviceConnection = object : ServiceConnection {
            override fun onServiceConnected(component: ComponentName, binder: IBinder) {
                if (finished) return
                try {
                    Messenger(binder).send(
                        Message.obtain(null, ScheduleOcrService.MESSAGE_EXTRACT).apply {
                            data = Bundle().apply {
                                putString(ScheduleOcrService.KEY_URI, uri.toString())
                                putString(ScheduleOcrService.KEY_NAME, name)
                                putBoolean(ScheduleOcrService.KEY_ROSTER_TABLE, rosterTable)
                                putBoolean(
                                    ScheduleOcrService.KEY_FORCE_VISUAL_VERIFICATION,
                                    forceVisualVerification,
                                )
                            }
                            replyTo = client
                        },
                    )
                } catch (_: Exception) {
                    finish {
                        pending.error(
                            "ocr_unavailable",
                            "The document reader stopped before it could finish.",
                            null,
                        )
                    }
                }
            }

            override fun onServiceDisconnected(component: ComponentName) {
                finish {
                    pending.error(
                        "ocr_unavailable",
                        "The document reader stopped before it could finish.",
                        null,
                    )
                }
            }
        }
        connection = serviceConnection

        val serviceIntent = Intent(this, ScheduleOcrService::class.java).apply {
            data = uri
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            if (!bindService(serviceIntent, serviceConnection, BIND_AUTO_CREATE)) {
                finish {
                    pending.error(
                        "ocr_unavailable",
                        "The document reader could not be started.",
                        null,
                    )
                }
            }
        } catch (_: Exception) {
            finish {
                pending.error(
                    "ocr_unavailable",
                    "The document reader could not be started.",
                    null,
                )
            }
        }
    }

    private fun documentName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (column >= 0) return cursor.getString(column) ?: "calendar.ics"
                }
            }
        return "calendar.ics"
    }

    private fun offerTableSource(data: Intent?, uri: Uri): String? {
        val flags = data?.flags ?: return null
        val hasRead = flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0
        val canPersist = flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION != 0
        if (uri.scheme != "content" || !hasRead || !canPersist) return null
        // Older builds could leave a read grant after a rejected spreadsheet.
        // Retire only the reselected file and never touch a saved draft.
        if (!getSharedPreferences("studyshift_import_draft", MODE_PRIVATE).contains("draft_v1")) {
            releasePersistedImportUri(uri)
        }
        offeredTableSource = uri
        return uri.toString()
    }

    private fun releasePersistedImportUri(uri: Uri) {
        runCatching {
            if (contentResolver.persistedUriPermissions.any {
                    it.uri == uri && it.isReadPermission
                }) {
                contentResolver.releasePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            }
        }
    }

    private fun draftSourceUri(encodedDraft: String?): Uri? = runCatching {
        val state = encodedDraft?.let(::JSONObject)?.optJSONObject("state")
        (state?.opt("pendingTableSourceUri") as? String)
            ?.takeIf(String::isNotBlank)
            ?.let(Uri::parse)
            ?.takeIf { it.scheme == "content" }
    }.getOrNull()

    private fun readDocument(uri: Uri, maxBytes: Int): ByteArray {
        val input = contentResolver.openInputStream(uri)
            ?: throw IOException("Could not open the selected backup.")
        return DocumentStreamReader.readLimited(input, maxBytes)
    }

    private fun checkOcrDocumentSize(uri: Uri) {
        val descriptor = contentResolver.openFileDescriptor(uri, "r")
            ?: throw IOException("Selected document unavailable.")
        val reportedBytes = descriptor.use { it.statSize }
        val input = contentResolver.openInputStream(uri)
            ?: throw IOException("Selected document unavailable.")
        input.use { requireOcrFileWithinLimit(reportedBytes, it, MAX_OCR_FILE_BYTES) }
    }

    companion object {
        const val EXTRA_SCHEDULE_DESTINATION = "app.shiftstudy.schedule_destination"
        private const val SAVE_BACKUP_REQUEST = 5311
        private const val OPEN_BACKUP_REQUEST = 5312
        private const val OPEN_CALENDAR_REQUEST = 5313
        private const val OPEN_UNIFIED_IMPORT_REQUEST = 5317
        private const val SAVE_CALENDAR_REQUEST = 5314
        private const val OPEN_OCR_IMPORT_REQUEST = 5315
        private const val OPEN_ROSTER_TABLE_REQUEST = 5316
        private const val MAX_CALENDAR_BYTES = 5 * 1024 * 1024
        private const val MAX_OCR_FILE_BYTES = 10 * 1024 * 1024
    }
}

internal fun requireOcrFileWithinLimit(
    reportedBytes: Long,
    input: InputStream,
    maxBytes: Int,
) {
    if (reportedBytes > maxBytes) {
        throw IOException("Selected document exceeds the 10 MB import limit.")
    }

    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
    var bytesRead = 0L
    while (true) {
        val count = input.read(buffer)
        if (count < 0) return
        if (count == 0) {
            if (input.read() < 0) return
            bytesRead++
            if (bytesRead > maxBytes) {
                throw IOException("Selected document exceeds the 10 MB import limit.")
            }
            continue
        }
        bytesRead += count
        if (bytesRead > maxBytes) {
            throw IOException("Selected document exceeds the 10 MB import limit.")
        }
    }
}
