package com.opentangle.hilltop

import android.app.Application
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import org.json.JSONArray
import org.json.JSONObject

// The process owns Go. A new screen replaces only the destination of events.
class Client : Application() {
    private external fun exchange(action: String, data: ByteArray = byteArrayOf()): ByteArray
    private val queue = Executors.newSingleThreadExecutor()
    var page: ((String) -> Unit)? = null

    override fun onCreate() {
        super.onCreate()
        System.loadLibrary("hilltop")
        val folders = JSONArray(listOf(noBackupFilesDir.resolve("profile").absolutePath, cacheDir.absolutePath))
        exchange("init", folders.toString().toByteArray())
        val main = Handler(Looper.getMainLooper())
        thread(name = "Hilltop events") {
            while (true) {
                val text = exchange("next").decodeToString()
                main.post { page?.invoke(text) }
            }
        }
    }

    val notices by lazy { Notices(this) }
    fun background(vararg args: String, input: String = ""): String {
        val request = JSONObject().put("args", JSONArray(args.toList())).put("input", input)
        return exchange("background", request.toString().toByteArray()).decodeToString()
    }
    fun sound(): String = JSONObject(exchange("kept").decodeToString().ifEmpty { "{}" }).optString("sound", "system")

    @Volatile var listening = false
        private set

    fun start() {
        listening = true
        queue.execute { exchange("start") }
    }
    fun stop() {
        listening = false
        queue.execute { exchange("stop") }
    }
    fun call(text: String) = queue.execute { exchange("call", text.toByteArray()) }
    var fileJobs = 0 // updated on the main thread, across screen recreation
    val files = Executors.newFixedThreadPool(2)
    fun importFile(data: String) = exchange("import", data.toByteArray()).decodeToString()
    fun clip(path: String) = JSONObject(exchange("clip", path.toByteArray()).decodeToString())
    fun image(id: String) = exchange("image", id.toByteArray())
    fun link(address: String) = exchange("link", address.toByteArray()).decodeToString()
    fun updatePath() = exchange("update-path").decodeToString()
    fun updateFailed() = queue.execute { exchange("update-failed") }
}
