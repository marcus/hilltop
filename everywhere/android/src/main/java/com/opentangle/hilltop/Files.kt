package com.opentangle.hilltop

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.FileProvider
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

private const val PICK = 31
private const val CAMERA = 32
private const val HANDOFF = 33

class Files(private val screen: MainActivity, private val client: Client) {
    private val resolver get() = screen.contentResolver
    private val clipboard get() = screen.getSystemService(ClipboardManager::class.java)
    private var choosing: ((Any) -> Unit)? = null
    private var camera: Uri? = null
    private var forIcon = false
    private val incoming = mutableListOf<String>()
    private var text = ""
    private var outside = false
    val busy get() = choosing != null || camera != null || outside || incoming.isNotEmpty() || client.fileJobs > 0

    fun restore(state: Bundle) {
        camera = state.getString("camera")?.let(Uri::parse)
        state.getStringArrayList("incoming")?.let(incoming::addAll)
        text = state.getString("sharedText").orEmpty()
    }

    fun save(state: Bundle) {
        state.putString("camera", camera?.toString())
        state.putStringArrayList("incoming", ArrayList(incoming))
        state.putString("sharedText", text)
    }

    private fun streams(clip: ClipData?) = (0 until (clip?.itemCount ?: 0)).mapNotNull {
        clip?.getItemAt(it)?.uri?.takeIf { uri -> uri.scheme == "content" }?.toString()
    }

    @Suppress("DEPRECATION")
    fun take(intent: Intent) {
        val uris = streams(intent.clipData).ifEmpty {
            val shared = if (intent.action == Intent.ACTION_SEND_MULTIPLE)
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            shared.filter { it.scheme == "content" }.map { it.toString() }
        }
        incoming.addAll(uris)
        text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
        screen.event("given", null)
    }

    fun given() = JSONArray(incoming).also { incoming.clear() }
    fun givenText() = text.also { text = "" }
    fun pasted() = JSONArray(streams(clipboard.primaryClip))

    private fun uri(file: File) = FileProvider.getUriForFile(screen, "${screen.packageName}.handoff", file)

    private fun photo() = File.createTempFile("Photo", ".jpg", File(screen.cacheDir, "handoff/camera").apply { mkdirs() })

    // Go reads no HEIC, which many phones take their photos in.
    private fun readable(address: String): String {
        val from = Uri.parse(address)
        if (resolver.getType(from) !in setOf("image/heic", "image/heif")) return address
        val picture = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, from)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetSampleSize(maxOf(1, minOf(info.size.width, info.size.height) / 1024))
        }
        val file = photo()
        file.outputStream().use { picture.compress(Bitmap.CompressFormat.JPEG, 95, it) }
        return uri(file).toString()
    }

    // "Photo" is one picture for an icon.
    @Suppress("DEPRECATION")
    fun choose(source: String, reply: (Any) -> Unit) {
        choosing = reply
        forIcon = source == "Photo"
        try {
            val intent = when {
                source == "Camera" -> {
                    camera = uri(photo())
                    Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                        putExtra(MediaStore.EXTRA_OUTPUT, camera)
                        clipData = ClipData.newRawUri("Photo", camera)
                        addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                }
                source.startsWith("Photo") && Build.VERSION.SDK_INT >= 33 -> Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                    type = "image/*"
                    if (!forIcon) putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, minOf(30, MediaStore.getPickImagesMaxLimit()))
                }
                else -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (source.startsWith("Photo")) "image/*" else "*/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, !forIcon)
                }
            }
            screen.startActivityForResult(intent, if (source == "Camera") CAMERA else PICK)
        } catch (_: Exception) {
            choosing = null
            reply(JSONObject.NULL)
            Toast.makeText(screen, "Couldn’t open $source.", Toast.LENGTH_SHORT).show()
        }
    }

    fun result(code: Int, status: Int, intent: Intent?) {
        if (code == HANDOFF) outside = false
        if (code != CAMERA && code != PICK) return
        val picked = when {
            status != Activity.RESULT_OK -> emptyList()
            code == CAMERA -> listOfNotNull(camera?.toString())
            else -> streams(intent?.clipData).ifEmpty {
                listOfNotNull(intent?.data?.takeIf { it.scheme == "content" }?.toString())
            }
        }
        if (code == CAMERA && picked.isEmpty()) camera?.let { resolver.delete(it, null, null) }
        camera = null
        // The system may have remade the whole activity while the picker was open.
        val reply = choosing
        choosing = null
        if (reply != null && forIcon && picked.isNotEmpty()) client.files.execute {
            val ready = try { readable(picked[0]) } catch (_: Exception) { picked[0] }
            screen.runOnUiThread { reply(JSONArray(listOf(ready))) }
        } else if (reply != null) reply(JSONArray(picked)) else if (picked.isNotEmpty()) {
            incoming.addAll(picked)
            screen.event("given", null)
        }
    }

    // Keep large files out of both JavaScript and the Java heap. Go owns the
    // descriptor from detachFd onwards, including pipes from cloud drives.
    fun import(id: String, address: String, reply: (Any) -> Unit) {
        val uri = Uri.parse(address)
        background("Hilltop couldn’t read this file.", reply) {
            require(uri.scheme == "content")
            val photo = uri.authority == "${screen.packageName}.handoff" && uri.path?.startsWith("/shared/camera/") == true
            val name = if (photo) "Photo.jpg" else resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            } ?: "File"
            val data = JSONObject().put("id", id).put("name", name)
            val fd = requireNotNull(resolver.openFileDescriptor(uri, "r")).detachFd()
            val result = JSONObject(client.importFile(data.put("fd", fd).toString()))
            if (photo) resolver.delete(uri, null, null)
            result
        }
    }

    @Suppress("DEPRECATION")
    fun handOut(method: String, path: String, reply: (Any) -> Unit) {
        val file = File(path)
        val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
        if (method == "SaveFile") {
            background("Hilltop couldn’t save this file to Downloads.", reply) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
                    put(MediaStore.MediaColumns.MIME_TYPE, type)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val dest = requireNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values))
                try {
                    requireNotNull(resolver.openOutputStream(dest)).use { out -> file.inputStream().use { it.copyTo(out) } }
                    values.clear()
                    values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                    check(resolver.update(dest, values, null, null) == 1)
                } catch (e: Exception) {
                    resolver.delete(dest, null, null)
                    throw e
                }
                JSONObject()
            }
            return
        }
        try {
            val source = uri(file)
            val clip = ClipData.newUri(resolver, file.name, source)
            if (method == "CopyFile" || method == "CopyMarked") clipboard.setPrimaryClip(clip)
            else {
                val share = method == "ShareFile"
                val intent = if (share) Intent(Intent.ACTION_SEND).setType(type).putExtra(Intent.EXTRA_STREAM, source)
                    else Intent(Intent.ACTION_VIEW).setDataAndType(source, type)
                intent.clipData = clip
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                screen.startActivityForResult(if (share) Intent.createChooser(intent, null) else intent, HANDOFF)
                outside = true
            }
            reply(JSONObject())
        } catch (_: Exception) {
            reply(failure("Nothing here opens this file. Save it to Downloads instead."))
        }
    }

    private fun failure(why: String) = JSONObject().put("error", JSONObject().put("code", "file").put("message", why))

    private fun background(why: String, reply: (Any) -> Unit, work: () -> JSONObject) {
        client.fileJobs++
        client.files.execute {
            val answer = try { work() } catch (_: Exception) { failure(why) }
            screen.runOnUiThread { client.fileJobs--; reply(answer) }
        }
    }
}
