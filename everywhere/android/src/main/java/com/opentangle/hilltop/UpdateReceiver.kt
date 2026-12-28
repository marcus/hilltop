package com.opentangle.hilltop

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Updates.ACTION_RESULT -> result(context, intent)
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                if (Updates.takeRelaunch(context)) {
                    val launch = Intent(context, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    try { context.startActivity(launch) } catch (_: Exception) { }
                }
            }
        }
    }

    private fun result(context: Context, intent: Intent) {
        val sessionId = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        val interactive = intent.getBooleanExtra(Updates.EXTRA_INTERACTIVE, false)
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                if (!interactive) {
                    // Never interrupt another app; keep Update ready for next time.
                    Updates.abandon(context, sessionId)
                    return
                }
                val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm != null) {
                    confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    try {
                        context.startActivity(confirm)
                    } catch (_: Exception) {
                        Updates.abandon(context, sessionId)
                        Updates.setRelaunch(context, false)
                    }
                } else {
                    Updates.abandon(context, sessionId)
                    Updates.setRelaunch(context, false)
                }
            }
            PackageInstaller.STATUS_SUCCESS -> Updates.finished(sessionId)
            PackageInstaller.STATUS_FAILURE_ABORTED -> {
                Updates.finished(sessionId)
                Updates.setRelaunch(context, false)
            }
            else -> {
                Updates.finished(sessionId)
                Updates.setRelaunch(context, false)
                if (interactive) (context.applicationContext as? Client)?.updateFailed()
            }
        }
    }
}
