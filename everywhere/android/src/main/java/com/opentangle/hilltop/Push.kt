package com.opentangle.hilltop

import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequest
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.util.UUID
import kotlin.concurrent.thread
import org.json.JSONArray
import org.json.JSONObject

class Push : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        receive(this, message.data["sync"], message.data["t"], message.priority == RemoteMessage.PRIORITY_HIGH)
    }
    override fun onNewToken(token: String) = register(this, token)

    companion object {
        fun update(client: Client) {
            if (FirebaseApp.getApps(client).isEmpty()) return
            if (client.notices.enabled) {
                FirebaseMessaging.getInstance().token.addOnSuccessListener { register(client, it) }
            } else register(client, null)
        }

        fun register(context: Context, token: String?) {
            enqueue(context, Data.Builder().putString("action", "register").putString("token", token))
        }

        fun receive(context: Context, sync: String?, tag: String?, urgent: Boolean) {
            if (sync != null && sync != "read" && sync != "chat") return
            if (sync != "read" && tag.isNullOrEmpty()) return
            enqueue(context, Data.Builder().putString("action", sync ?: "wake").putString("tag", tag), urgent)
        }

        // A read mark or deletion must not overtake the message it clears.
        fun enqueue(context: Context, data: Data.Builder, urgent: Boolean = false) {
            val work = OneTimeWorkRequest.Builder(NoticeWork::class.java).setInputData(data.build())
            if (urgent && Build.VERSION.SDK_INT >= 31) work.setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
            WorkManager.getInstance(context).enqueueUniqueWork("notices", ExistingWorkPolicy.APPEND_OR_REPLACE, work.build())
        }
    }
}

class NoticeAction : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val chat = intent.getStringExtra("chat") ?: return
        val action = intent.action ?: return
        val data = Data.Builder().putString("action", action).putString("chat", chat)
        if (action != "reply") {
            Push.enqueue(context, data, true)
            return
        }
        // WorkManager caps its input at 10 KiB and keeps it after completion.
        // Let the command keep the actual reply in its own outbox instead.
        val words = RemoteInput.getResultsFromIntent(intent)?.getCharSequence("reply")?.toString()
        if (words.isNullOrBlank()) return
        val client = context.applicationContext as Client
        val done = goAsync()
        thread(name = "Hilltop reply") {
            try {
                val args = mutableListOf("send", chat, "-", "--local", "--id", UUID.randomUUID().toString().replace("-", ""))
                val where = intent.getStringExtra("thread").orEmpty()
                if (where.isNotEmpty()) args.addAll(listOf("--reply", where))
                val seen = intent.getStringExtra("seen").orEmpty()
                if (seen.isNotEmpty()) args.addAll(listOf("--seen", seen))
                val result = JSONObject(client.background(*args.toTypedArray(), input = words))
                if (result.has("error")) {
                    client.notices.show(chat, "Reply not sent", null, words, "none", where)
                } else {
                    client.notices.withdraw(chat)
                    Push.enqueue(client, data, true)
                }
            } finally { done.finish() }
        }
    }
}

class NoticeWork(context: Context, params: WorkerParameters) : Worker(context, params) {
    private val client = context.applicationContext as Client
    private val notices get() = client.notices
    private fun run(vararg args: String) = JSONObject(client.background(*args))

    override fun doWork(): Result {
        val action = inputData.getString("action")
        val chat = inputData.getString("chat").orEmpty()
        when (action) {
            "register" -> {
                val token = inputData.getString("token")
                if (token != null && notices.enabled) run("push", "register", "--env", "android", "--token", token)
                else run("push", "unregister")
            }
            "read" -> {
                val marks = run("push", "read-marks").optJSONArray("chats_read")
                marks?.each { notices.count(it.getString("chat"), it.optInt("unread")) }
            }
            "chat", "wake" -> {
                // The foreground listener claims its own wakes. The page knows
                // which chat is visible and whether to notify about it.
                if (action == "wake" && client.listening) return Result.success()
                val tag = inputData.getString("tag") ?: return Result.success()
                val view = if (action == "chat") run("push", "wake", "--tag", tag, "--background")
                    else run("push", "wake", "--tag", tag)
                if (view.optBoolean("device_removed")) notices.clear()
                if (view.optBoolean("found") && !(action == "chat" && view.optBoolean("offline"))) {
                    val key = view.optString("chat")
                    if (view.optBoolean("already_read")) notices.withdraw(key)
                    else view.optJSONArray("deleted")?.let { notices.removeDeleted(key, it) }
                    if (action == "wake" && view.optBoolean("should_notify")) {
                        if (key.isEmpty()) {
                            view.optJSONArray("invitations")?.each { notices.invitation(it) }
                        } else {
                            val wake = view.optJSONObject("wake")
                            if (wake != null) {
                                val current = run("chat", key, "--local")
                                wake.put("unread", current.optInt("unread"))
                                wake.put("group", current.optString("group"))
                            }
                            notices.show(key, view.optString("title"), wake, "New message", client.sound())
                        }
                    }
                }
            }
            "reply", "mark", "accept", "ignore" -> {
                val result = when (action) {
                    "reply" -> run("sync")
                    "mark" -> run("read", chat)
                    else -> run(action, chat.removePrefix("invite/"))
                }
                if (!result.has("error")) {
                    if (action != "reply") notices.withdraw(chat)
                    run("push", "read-marks", "--publish")
                }
            }
        }
        return Result.success()
    }
}

inline fun JSONArray.each(block: (JSONObject) -> Unit) {
    for (i in 0 until length()) block(getJSONObject(i))
}
