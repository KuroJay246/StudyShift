package app.shiftstudy.mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

class UpdateInstallStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_INSTALL_STATUS) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirmation = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                } ?: return
                confirmation.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(confirmation)
            }
            PackageInstaller.STATUS_SUCCESS -> {
                // Only our own user-confirmed install session may return to the app.
                // An unrelated package replacement must never bring us forward.
                if (intent.getStringExtra(PackageInstaller.EXTRA_PACKAGE_NAME) != context.packageName ||
                    intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) < 0
                ) return
                val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
                    ?: return
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                try {
                    context.startActivity(launch)
                } catch (_: android.content.ActivityNotFoundException) {
                    // The launcher alias may have changed during replacement.
                } catch (_: SecurityException) {
                    // Respect Android's background launch policy.
                }
            }
            else -> {
                // Keep installer diagnostics local and content-free.
                context.getSharedPreferences("app_update_status", Context.MODE_PRIVATE)
                    .edit()
                    .putInt("last_install_status", intent.getIntExtra(
                        PackageInstaller.EXTRA_STATUS,
                        PackageInstaller.STATUS_FAILURE,
                    ))
                    .apply()
            }
        }
    }

    companion object {
        const val ACTION_INSTALL_STATUS = "app.shiftstudy.action.UPDATE_INSTALL_STATUS"
    }
}
