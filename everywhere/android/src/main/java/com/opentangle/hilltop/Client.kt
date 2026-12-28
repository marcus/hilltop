package com.opentangle.hilltop

import android.app.Application
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import java.util.concurrent.Executors
import kotlin.concurrent.thread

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

    fun start() = queue.execute { exchange("start") }
    fun stop() = queue.execute { exchange("stop") }
    fun call(text: String) = queue.execute { exchange("call", text.toByteArray()) }
    val files = Executors.newFixedThreadPool(2)
    fun importFile(data: String) = exchange("import", data.toByteArray()).decodeToString()
    fun image(id: String) = exchange("image", id.toByteArray())
    fun link(address: String) = exchange("link", address.toByteArray()).decodeToString()
}
