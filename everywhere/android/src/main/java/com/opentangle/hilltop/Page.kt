package com.opentangle.hilltop

import android.content.res.AssetFileDescriptor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.webkit.MimeTypeMap
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import java.io.File
import java.io.IOException

const val ORIGIN = "https://appassets.androidplatform.net"
const val HOME = "$ORIGIN/index.html"

// A frame can have a player of its own. The top-level page never goes
// anywhere, and even missing files at our origin never go to the network.
class Page(
    private val client: Client,
    private val open: (Uri) -> Unit,
    private val gone: () -> Unit
) : WebViewClient() {
    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        gone()
        return true
    }

    private val players = setOf("www.youtube-nocookie.com", "player.vimeo.com")

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        val url = request.url
        if (!request.isForMainFrame) return url.scheme != "https" || url.authority !in players
        if (request.hasGesture()) open(url)
        return true
    }

    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
        val url = request.url
        if (request.isForMainFrame && url.toString() != HOME) return missing()
        if (!url.toString().startsWith("$ORIGIN/")) {
            // Only the players can make requests outside the app. The
            // document policy below applies even after a frame is added.
            return if (url.scheme == "https" && !request.isForMainFrame) null else missing()
        }
        val path = url.path?.removePrefix("/") ?: return missing()
        if (path.startsWith("clip/")) return video("/$path", request)
        if (path.startsWith("picture/")) {
            val bytes = client.image(path.substringAfter('/'))
            if (bytes.isEmpty()) return missing()
            val type = if (bytes.first() == 0xff.toByte()) "image/jpeg" else "image/png"
            return WebResourceResponse(type, null, 200, "OK",
                mapOf("Cross-Origin-Resource-Policy" to "same-origin", "Cache-Control" to "no-store"), bytes.inputStream())
        }
        if (path != "index.html" && path != "wails/runtime.js" && !path.startsWith("assets/")) return missing()
        val asset = try { client.assets.open(path) } catch (_: IOException) { return missing() }
        // The desktop page names its loopback player. Here the document
        // already has an HTTPS origin, so the named players run directly.
        val frames = players.joinToString(" ") { "https://$it" }
        val stream = if (path == "index.html") asset.bufferedReader().use {
            it.readText().replace("frame-src http://127.0.0.1:*", "frame-src $frames").byteInputStream()
        } else asset
        val type = when (val ext = path.substringAfterLast('.')) {
            "js" -> "application/javascript"
            else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
        }
        val policy = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
            "img-src 'self' data: blob:; connect-src 'self'; font-src 'self'; media-src 'self' https:; frame-src $frames; " +
            "frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
        return WebResourceResponse(type, "UTF-8", 200, "OK",
            mapOf("Referrer-Policy" to "origin", "Content-Security-Policy" to policy, "X-Content-Type-Options" to "nosniff"), stream)
    }

    // Only Go can issue a clip URL. Each seek opens its own stream.
    private fun video(path: String, request: WebResourceRequest): WebResourceResponse {
        val clip = client.clip(path)
        val file = clip.optString("Path").ifEmpty { return missing() }
        val fd = try { ParcelFileDescriptor.open(File(file), ParcelFileDescriptor.MODE_READ_ONLY) } catch (_: IOException) { return missing() }
        val type = clip.getString("Type")
        val headers = mutableMapOf("Cross-Origin-Resource-Policy" to "same-origin",
            "Cache-Control" to "no-store", "X-Content-Type-Options" to "nosniff", "Accept-Ranges" to "bytes")
        try {
            val size = fd.statSize
            val range = request.requestHeaders.entries.firstOrNull { it.key.equals("Range", true) }?.value
            val span = range?.let { Regex("bytes=([0-9]+)-([0-9]*)").matchEntire(it) }
            val start = span?.groupValues?.get(1)?.toLongOrNull()
            if (start == null) {
                headers["Content-Length"] = "$size"
                return WebResourceResponse(type, null, 200, "OK", headers, ParcelFileDescriptor.AutoCloseInputStream(fd))
            }
            val end = minOf(span.groupValues[2].toLongOrNull() ?: size - 1, size - 1)
            if (start > end) {
                fd.close()
                headers["Content-Range"] = "bytes */$size"
                return WebResourceResponse(type, null, 416, "Range Not Satisfiable", headers, null)
            }
            val stream = AssetFileDescriptor(fd, start, end - start + 1).createInputStream()
            headers["Content-Range"] = "bytes $start-$end/$size"
            headers["Content-Length"] = "${end - start + 1}"
            return WebResourceResponse(type, null, 206, "Partial Content", headers, stream)
        } catch (_: IOException) {
            fd.close()
            return missing()
        }
    }

    private fun missing() = WebResourceResponse("text/plain", "UTF-8", 404, "Not found", emptyMap(), null)
}
