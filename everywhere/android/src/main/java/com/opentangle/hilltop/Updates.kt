package com.opentangle.hilltop

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

// Installs a verified APK that Go downloaded, either on Restart to Update or in
// the background on Android 12+ once Android allows Hilltop to update itself.
object Updates {
    const val ACTION_RESULT = "com.opentangle.hilltop.UPDATE_RESULT"
    const val EXTRA_INTERACTIVE = "interactive"

    private const val PREFS = "hilltop_update"
    private const val NOTIFY = "notify"

    private val installing = AtomicBoolean(false)
    private val activeSession = AtomicInteger(-1)
    @Volatile private var waitingForPermission = false

    fun install(activity: Activity, client: Client) {
        val path = client.updatePath()
        if (path.isEmpty()) {
            client.updateFailed()
            return
        }
        val apk = File(path)
        if (!apk.isFile) {
            client.updateFailed()
            return
        }
        if (!activity.packageManager.canRequestPackageInstalls()) {
            waitingForPermission = true
            val settings = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${activity.packageName}")
            )
            activity.startActivity(settings)
            return
        }
        // Abandon any previous uncommitted session if the user tapped Restart again.
        abandon(activity)
        commit(activity.applicationContext, apk, interactive = true, client = client)
    }

    fun onResume(activity: Activity, client: Client) {
        if (!waitingForPermission) return
        waitingForPermission = false
        if (activity.packageManager.canRequestPackageInstalls()) {
            install(activity, client)
        }
    }

    fun installInBackground(context: Context, client: Client) {
        if (waitingForPermission) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (!context.packageManager.canRequestPackageInstalls()) return
        val path = client.updatePath()
        if (path.isEmpty()) return
        val apk = File(path)
        if (!apk.isFile) return
        commit(context.applicationContext, apk, interactive = false, client = client)
    }

    private fun commit(context: Context, apk: File, interactive: Boolean, client: Client) {
        if (!installing.compareAndSet(false, true)) return
        thread(name = "Hilltop update") {
            // Package replacement stops this process, including the installing activity.
            setNotify(context, interactive)
            val installer = context.packageManager.packageInstaller
            var session: PackageInstaller.Session? = null
            var sessionId = -1
            try {
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                    setAppPackageName(context.packageName)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        setPackageSource(PackageInstaller.PACKAGE_SOURCE_OTHER)
                    }
                }
                sessionId = installer.createSession(params)
                activeSession.set(sessionId)
                session = installer.openSession(sessionId)
                session.openWrite("hilltop.apk", 0, apk.length()).use { out ->
                    apk.inputStream().use { input -> input.copyTo(out) }
                    session.fsync(out)
                }
                val callback = Intent(context, UpdateReceiver::class.java)
                    .setAction(ACTION_RESULT)
                    .putExtra(EXTRA_INTERACTIVE, interactive)
                // PackageInstaller fills EXTRA_STATUS and EXTRA_INTENT into this PendingIntent.
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
                val pending = PendingIntent.getBroadcast(context, sessionId, callback, flags)
                session.commit(pending.intentSender)
                session.close()
                session = null
            } catch (_: Exception) {
                try { session?.abandon() } catch (_: Exception) { }
                try { if (sessionId >= 0) installer.abandonSession(sessionId) } catch (_: Exception) { }
                activeSession.compareAndSet(sessionId, -1)
                installing.set(false)
                if (interactive) {
                    setNotify(context, false)
                    client.updateFailed()
                }
            }
        }
    }

    fun abandon(context: Context, id: Int = activeSession.getAndSet(-1)) {
        if (id >= 0) {
            try { context.packageManager.packageInstaller.abandonSession(id) } catch (_: Exception) { }
        }
        installing.set(false)
    }

    fun finished(sessionId: Int) {
        if (sessionId >= 0) activeSession.compareAndSet(sessionId, -1) else activeSession.set(-1)
        installing.set(false)
    }

    fun setNotify(context: Context, value: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean(NOTIFY, value).commit()
    }

    fun takeNotify(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val want = prefs.getBoolean(NOTIFY, false)
        if (want) prefs.edit().putBoolean(NOTIFY, false).apply()
        return want
    }
}
