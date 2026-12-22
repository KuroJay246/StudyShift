package app.shiftstudy.mobile

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.os.Build
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipFile

internal object StudyShiftUpdateInstaller {
    private const val PRODUCTION_APPLICATION_ID = "app.shiftstudy.mobile"

    fun updateDirectory(activity: Activity): File = updateDirectory(activity.cacheDir)

    internal fun updateDirectory(cacheDirectory: File): File {
        val directory = File(cacheDirectory, "updates")
        require(directory.isDirectory || directory.mkdirs()) {
            "Unable to prepare app update storage."
        }
        return directory.canonicalFile
    }

    internal fun validateUpdateIdentity(
        activityPackageName: String,
        requestedPackageName: String,
        archivePackageName: String,
        installedSignerSha256: String?,
        requestedSignerSha256: String,
        archiveSignerSha256: String?,
    ) {
        require(activityPackageName == PRODUCTION_APPLICATION_ID &&
            requestedPackageName == activityPackageName &&
            archivePackageName == activityPackageName
        ) {
            "Updates are supported only by the StudyShift app."
        }
        require(installedSignerSha256 != null &&
            installedSignerSha256.equals(requestedSignerSha256, ignoreCase = true) &&
            installedSignerSha256.equals(archiveSignerSha256, ignoreCase = true)
        ) {
            "The APK signing identity does not match the installed app."
        }
    }

    fun signingCertificateSha256(info: PackageInfo): String? {
        val signatures: Array<Signature>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = info.signingInfo ?: return null
            if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory
            }
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        }
        return signingCertificateSha256(signatures)
    }

    internal fun signingCertificateSha256(signatures: Array<Signature>?): String? {
        val signature = signatures?.singleOrNull() ?: return null
        return MessageDigest.getInstance("SHA-256")
            .digest(signature.toByteArray())
            .joinToString("") { "%02X".format(it) }
    }

    // mySessions survives activity/process recreation. Unsealed sessions
    // are incomplete copies and must not block a fresh install after a crash.
    fun hasPendingInstall(manager: PackageManager, app: String): Boolean =
        manager.packageInstaller.mySessions.any {
            isPendingSelfUpdate(app, it.appPackageName, it.isSealed)
        }

    internal fun isPendingSelfUpdate(app: String, target: String?, sealedSession: Boolean) =
        sealedSession && target == app

    // Called from worker threads. Serialize the check and commit so two
    // screens cannot both observe an empty queue and submit the same APK.
    @Synchronized
    fun validateAndOpen(
        activity: Activity,
        apkPath: String,
        expectedPackage: String,
        expectedVersion: String,
        expectedVersionCode: Long,
        expectedMinimumSdk: Int,
        expectedArchitectures: List<String>,
        expectedSigningCertificateSha256: String,
        expectedSha256: String,
    ) {
        val apkFile = File(apkPath).canonicalFile
        val updateRoot = updateDirectory(activity)
        require(apkFile.toPath().startsWith(updateRoot.toPath())) {
            "The update file is outside the app's temporary update folder."
        }
        require(apkFile.isFile) { "The verified update file is missing." }
        require(sha256(apkFile).equals(expectedSha256, ignoreCase = true)) {
            "The downloaded update checksum changed before installation."
        }

        val archiveInfo = archiveInfo(activity.packageManager, apkFile) ?:
            throw IllegalArgumentException("Android could not read the APK package.")
        val installedFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }
        val installedInfo = activity.packageManager.getPackageInfo(activity.packageName, installedFlags)
        validateUpdateIdentity(
            activityPackageName = activity.packageName,
            requestedPackageName = expectedPackage,
            archivePackageName = archiveInfo.packageName,
            installedSignerSha256 = signingCertificateSha256(installedInfo),
            requestedSignerSha256 = expectedSigningCertificateSha256,
            archiveSignerSha256 = signingCertificateSha256(archiveInfo),
        )
        require(archiveInfo.packageName == expectedPackage) {
            "The APK belongs to a different application."
        }
        require(archiveInfo.versionName == expectedVersion) {
            "The APK version name does not match the release information."
        }
        require(versionCode(archiveInfo) == expectedVersionCode) {
            "The APK version does not match the release information."
        }
        require(archiveInfo.applicationInfo?.minSdkVersion == expectedMinimumSdk) {
            "The APK Android requirement does not match the release information."
        }
        val packageAbis = ZipFile(apkFile).use { archive ->
            archive.entries().asSequence()
                .mapNotNull { entry ->
                    if (!entry.isDirectory && entry.name.startsWith("lib/")) {
                        entry.name.removePrefix("lib/").substringBefore('/')
                    } else null
                }
                .toSet()
        }
        require(packageAbis.isNotEmpty() &&
            packageAbis.any { it in expectedArchitectures && it in Build.SUPPORTED_ABIS }
        ) {
            "The APK does not include a supported Android architecture."
        }
        require(signingCertificateSha256(archiveInfo)?.equals(
            expectedSigningCertificateSha256,
            ignoreCase = true,
        ) == true) {
            "The APK signing identity does not match the installed app."
        }
        require(activity.packageManager.canRequestPackageInstalls()) {
            "Allow StudyShift to install updates in Android settings first."
        }

        if (hasPendingInstall(activity.packageManager, expectedPackage)) return
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            .apply {
                setAppPackageName(expectedPackage)
                setSize(apkFile.length())
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
                }
            }
        val sessionId = installer.createSession(params)
        try {
            installer.openSession(sessionId).use { session ->
                session.openWrite("base.apk", 0, apkFile.length()).use { output ->
                    apkFile.inputStream().buffered().use { input -> input.copyTo(output) }
                    session.fsync(output)
                }
                val statusIntent = Intent(activity, UpdateInstallStatusReceiver::class.java)
                    .setAction(UpdateInstallStatusReceiver.ACTION_INSTALL_STATUS)
                    .putExtra(PackageInstaller.EXTRA_SESSION_ID, sessionId)
                val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        PendingIntent.FLAG_MUTABLE
                    } else {
                        0
                    }
                val statusReceiver = PendingIntent.getBroadcast(
                    activity,
                    sessionId,
                    statusIntent,
                    pendingFlags,
                )
                session.commit(statusReceiver.intentSender)
            }
        } catch (error: Exception) {
            installer.abandonSession(sessionId)
            throw error
        }
    }

    fun archiveInfo(packageManager: PackageManager, apk: File): PackageInfo? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageManager.getPackageArchiveInfo(
                apk.path,
                PackageManager.GET_SIGNING_CERTIFICATES,
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(apk.path, PackageManager.GET_SIGNATURES)
        }

    fun versionCode(info: PackageInfo): Long = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        info.longVersionCode
    } else {
        @Suppress("DEPRECATION")
        info.versionCode.toLong()
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02X".format(it) }
    }
}
