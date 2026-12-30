package com.opentangle.hilltop

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Person
import android.app.RemoteInput
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.util.Base64
import com.caverock.androidsvg.SVG
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

private const val MESSAGE = 1
private const val SUMMARY = 2
private const val IDS = "hilltop.messages"

class Notices(private val client: Client) {
    private val manager = client.getSystemService(NotificationManager::class.java)
    val enabled get() = manager.areNotificationsEnabled()
    private var player: MediaPlayer? = null
    private val sounds = mapOf("bell" to R.raw.bell, "chirp" to R.raw.chirp, "glass" to R.raw.glass,
        "marimba" to R.raw.marimba, "pebble" to R.raw.pebble)

    private fun sound(name: String): Uri? = when (name) {
        "", "none" -> null
        in sounds -> Uri.parse("android.resource://${client.packageName}/raw/$name")
        else -> Settings.System.DEFAULT_NOTIFICATION_URI
    }

    fun play(name: String) {
        player?.release()
        player = sound(name)?.let { MediaPlayer.create(client, it) }
        player?.apply { setOnCompletionListener { it.release(); player = null }; start() }
    }

    private fun channel(name: String): String {
        val tone = name.ifBlank { "none" }
        val key = "chat.$tone"
        if (manager.getNotificationChannel(key) == null) {
            val label = if (tone == "system") "Messages" else "Messages (${tone.replaceFirstChar(Char::uppercase)})"
            val channel = NotificationChannel(key, label, NotificationManager.IMPORTANCE_HIGH)
            channel.setSound(sound(tone), AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            channel.enableVibration(tone != "none")
            manager.createNotificationChannel(channel)
        }
        return key
    }

    private val artwork by lazy {
        JSONObject(client.resources.openRawResource(R.raw.icons).bufferedReader().use { it.readText() })
    }

    private fun draw(kind: String, inside: String): Icon {
        val outline = artwork.getJSONObject("outline").getString(kind)
        val svg = """<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 100 100"><clipPath id="o">$outline</clipPath><g clip-path="url(#o)">$inside</g></svg>"""
        val bitmap = Bitmap.createBitmap(120, 120, Bitmap.Config.ARGB_8888)
        SVG.getFromString(svg).renderToCanvas(Canvas(bitmap))
        return Icon.createWithBitmap(bitmap)
    }

    private fun avatar(from: JSONObject?): Icon? {
        val photo = from?.optString("picture").orEmpty()
        if (photo.isNotEmpty()) try {
            val data = Base64.encodeToString(File(photo).readBytes(), Base64.NO_WRAP)
            return draw(if (from?.optString("agent").isNullOrEmpty()) "person" else "agent",
                """<image width="100" height="100" xlink:href="data:image/jpeg;base64,$data"/>""")
        } catch (_: Exception) {}
        val name = from?.optString("icon").orEmpty()
        val icons = artwork.getJSONArray("all")
        for (i in 0 until icons.length()) {
            val icon = icons.getJSONObject(i)
            if (icon.getString("name") == name) return draw(icon.getString("kind"), icon.getString("svg"))
        }
        return null
    }

    private fun builder(chat: String, thread: String, tone: String): Notification.Builder {
        val open = Intent(client, MainActivity::class.java).setAction("open").setIdentifier(chat)
            .putExtra("chat", chat).putExtra("thread", thread)
        val tap = PendingIntent.getActivity(client, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(client, channel(tone)).setSmallIcon(R.drawable.ic_notice)
            .setContentIntent(tap).setAutoCancel(true).setVisibility(Notification.VISIBILITY_PRIVATE)
            .setCategory(Notification.CATEGORY_MESSAGE)
    }

    private fun action(label: String, op: String, chat: String, thread: String = "", seen: String = ""): Notification.Action {
        val intent = Intent(client, NoticeAction::class.java).setAction(op).setIdentifier(chat)
            .putExtra("chat", chat).putExtra("thread", thread).putExtra("seen", seen)
        val flags = if (op == "reply") PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE
        val pending = PendingIntent.getBroadcast(client, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or flags)
        val button = Notification.Action.Builder(null, label, pending)
        if (op == "reply") button.addRemoteInput(RemoteInput.Builder("reply").setLabel(label).build())
            .setSemanticAction(Notification.Action.SEMANTIC_ACTION_REPLY)
        return button.build()
    }

    fun updated() {
        if (!enabled) return
        val channel = NotificationChannel("updates", "Updates", NotificationManager.IMPORTANCE_LOW)
        channel.setShowBadge(false)
        manager.createNotificationChannel(channel)
        val launch = Intent(client, MainActivity::class.java)
        val open = PendingIntent.getActivity(client, 0, launch, PendingIntent.FLAG_IMMUTABLE)
        post("updated", 3, Notification.Builder(client, channel.id)
            .setSmallIcon(R.drawable.ic_notice).setContentTitle("Hilltop is updated")
            .setAutoCancel(true).setContentIntent(open).build())
    }

    fun invitation(i: JSONObject) {
        val who = listOf(i.optString("from"), i.optString("username").let { if (it.isEmpty()) "" else "@$it" })
            .filter { it.isNotEmpty() }.joinToString(" ").ifEmpty { "Someone" }
        show("invite/" + i.getString("id"), i.optString("group_title", "A chat"), null, "$who invited you", client.sound())
    }

    // The last message shown where it leads, as in questions.ts. A reply answers it if it is a question.
    private fun seenIn(wake: JSONObject?, thread: String): String {
        val said = wake?.optJSONArray("messages") ?: return ""
        return (said.length() - 1 downTo 0).map { said.getJSONObject(it) }.firstOrNull {
            if (thread.isEmpty()) it.optBoolean("in_chat", true) else it.optString("thread") == thread || it.optString("id") == thread
        }?.optString("id").orEmpty()
    }

    // Both the listener and push wake have already applied the person's
    // notification choices. One tag replaces exactly one chat.
    @Synchronized
    fun show(chat: String, title: String, wake: JSONObject?, text: String, tone: String, thread: String = "") {
        if (!enabled) return
        val where = wake?.optString("thread") ?: thread
        val notice = builder(chat, where, tone).setContentTitle(title).setContentText(text)
        if (chat.startsWith("invite/")) {
            notice.addAction(action("Join", "accept", chat)).addAction(action("Ignore", "ignore", chat))
        } else {
            notice.addAction(action("Reply", "reply", chat, where, seenIn(wake, where))).addAction(action("Mark as Read", "mark", chat))
        }
        val messages = wake?.optJSONArray("messages")
        if (messages != null && messages.length() > 0) {
            val group = wake.optString("group_title")
            val named = wake.optString("title", title)
            var place = if (group.isBlank()) named else "$named · $group"
            // A question on its own is named after who asks, as noticeOf in questions.ts has it.
            val asker = messages.getJSONObject(0).takeIf { messages.length() == 1 && it.has("question") }?.optJSONObject("from")?.optString("name").orEmpty()
            if (asker.isNotEmpty()) place = if (named == asker) "$asker asks" else "$asker asks in $place"
            notice.setContentTitle(place)
            val style = Notification.MessagingStyle(Person.Builder().setName("You").build())
                .setConversationTitle(place).setGroupConversation(true)
            val ids = arrayListOf<String>()
            for (index in maxOf(0, messages.length() - 5) until messages.length()) {
                val m = messages.getJSONObject(index)
                val from = m.optJSONObject("from")
                val person = Person.Builder().setName(from?.optString("name") ?: title)
                    .setIcon(avatar(from)).build()
                val body = (m.optJSONObject("question") ?: m.optJSONObject("announcement"))?.optString("title").orEmpty().ifEmpty { m.optString("text") }.ifEmpty { m.optString("summary", "New message") }
                style.addMessage(body, m.optLong("at"), person)
                ids.add(m.getString("id"))
            }
            notice.setStyle(style).addExtras(Bundle().apply { putStringArrayList(IDS, ids) })
            if (group.isNotEmpty()) {
                val key = wake.optString("group").ifBlank { group }
                notice.setGroup(key).setSubText(group)
            }
        }
        val count = wake?.optInt("unread") ?: 0
        post(chat, MESSAGE, notice.setNumber(maxOf(1, count)).build())
        summaries()
    }

    @Suppress("MissingPermission")
    private fun post(tag: String, id: Int, notification: Notification) {
        if (enabled) manager.notify(tag, id, notification)
    }

    @Synchronized
    fun withdraw(chat: String) {
        manager.cancel(chat, MESSAGE)
        summaries()
    }

    fun clear() {
        for (n in manager.activeNotifications) {
            if (n.id == MESSAGE || n.id == SUMMARY) manager.cancel(n.tag, n.id)
        }
    }

    fun removeDeleted(chat: String, deleted: JSONArray) {
        val current = manager.activeNotifications.find { it.id == MESSAGE && it.tag == chat } ?: return
        val ids = current.notification.extras.getStringArrayList(IDS) ?: return
        if ((0 until deleted.length()).any { deleted.optString(it) in ids }) withdraw(chat)
    }

    fun count(chat: String, unread: Int) = counts(JSONObject().put(chat, unread), false)

    // Android launchers that show numbers add the counts of active notices.
    @Synchronized
    fun counts(unread: JSONObject, all: Boolean = true) {
        for (n in manager.activeNotifications) {
            if (n.id != MESSAGE || n.tag == null || n.tag.startsWith("invite/") || !all && !unread.has(n.tag)) continue
            val count = unread.optInt(n.tag)
            if (count == 0) manager.cancel(n.tag, MESSAGE)
            else if (n.notification.number != count) {
                post(n.tag, MESSAGE, Notification.Builder.recoverBuilder(client, n.notification).setOnlyAlertOnce(true).setNumber(count).build())
            }
        }
        summaries()
    }

    private fun summaries() {
        val all = manager.activeNotifications
        val groups = all.filter { it.id == MESSAGE && it.notification.group != null }.groupBy { it.notification.group }
        for (summary in all.filter { it.id == SUMMARY }) {
            if (groups[summary.tag].orEmpty().size < 2) manager.cancel(summary.tag, SUMMARY)
        }
        for ((key, children) in groups) {
            if (children.size < 2) continue
            val last = children.maxBy { it.postTime }
            val title = last.notification.extras.getString(Notification.EXTRA_SUB_TEXT)
            val summary = builder("group/$key", "", "none").setContentTitle(title)
                .setContentIntent(last.notification.contentIntent).setGroup(key).setGroupSummary(true)
                .setOnlyAlertOnce(true).setGroupAlertBehavior(Notification.GROUP_ALERT_CHILDREN).build()
            post(key, SUMMARY, summary)
        }
    }
}
