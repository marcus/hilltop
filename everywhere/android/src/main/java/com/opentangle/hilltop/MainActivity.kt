package com.opentangle.hilltop

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.webkit.WebView
import android.widget.TextView
import android.window.OnBackInvokedDispatcher
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject

class MainActivity : Activity() {
    private val client get() = application as Client
    private val files by lazy { Files(this, client) }
    private lateinit var web: WebView
    private var invitation = ""
    private var gone = false
    private var ready = false
    private var started = false

    // Page admits only our packaged scripts. Only the main frame can make calls.
    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state == null) take(intent) else files.restore(state)
        if (Build.VERSION.SDK_INT >= 30) window.setDecorFitsSystemWindows(false)
        else window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        window.isNavigationBarContrastEnforced = false
        web = WebView(this)
        web.setBackgroundColor(Color.TRANSPARENT)
        web.settings.apply {
            javaScriptEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            textZoom = 100
        }
        web.webViewClient = Page(client, ::open) {
            gone = true
            client.page = null
            recreate()
        }
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            WebViewCompat.addWebMessageListener(web, "HilltopPhone", setOf(ORIGIN)) { _, message, origin, main, page ->
                if (main && origin.toString() == ORIGIN) {
                    client.page = page::postMessage
                    message.data?.let { receive(it) }
                }
            }
        } else {
            setContentView(TextView(this).apply {
                gravity = Gravity.CENTER
                setText(R.string.update_webview)
            })
            return
        }
        if (Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, ::back)
        }
        insets()
        setContentView(web)
        web.loadUrl(HOME)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        take(intent)
    }

    override fun onSaveInstanceState(state: Bundle) {
        files.save(state)
        super.onSaveInstanceState(state)
    }

    @Suppress("OVERRIDE_DEPRECATION")
    override fun onActivityResult(request: Int, status: Int, intent: Intent?) {
        super.onActivityResult(request, status, intent)
        files.result(request, status, intent)
    }

    private fun take(intent: Intent) {
        if (intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE) files.take(intent)
        if (intent.action == Intent.ACTION_VIEW && intent.scheme in setOf("hilltop", "https")) {
            invitation = client.link(intent.dataString.orEmpty())
            deliver()
        }
    }

    private fun deliver() {
        if (!ready || !started || invitation.isEmpty()) return
        event("link", invitation)
        invitation = ""
    }

    fun event(name: String, value: Any?) {
        client.page?.invoke(JSONObject().put("event", name).put("data", value).toString())
    }

    private fun open(uri: Uri) {
        if (uri.scheme !in setOf("https", "http", "mailto")) return
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
        } catch (_: ActivityNotFoundException) { }
    }

    private fun receive(text: String) {
        val call = JSONObject(text)
        val args = call.getJSONArray("args")
        fun reply(data: Any) {
            client.page?.invoke(JSONObject().put("id", call.getString("id")).put("data", data).toString())
        }
        when (call.getString("method")) {
            "Ready" -> {
                ready = true
                web.requestApplyInsets()
                deliver()
            }
            "Device" -> reply(JSONObject().put("name", Build.MODEL).put("kind", "android"))
            "Open" -> { open(Uri.parse(args.getString(0))); reply(JSONObject.NULL) }
            "Copy" -> {
                getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Hilltop", args.getString(0)))
                reply(true)
            }
            "Pasted" -> reply(getSystemService(ClipboardManager::class.java).primaryClip?.getItemAt(0)?.text?.toString().orEmpty())
            "Close", "Quit" -> { reply(JSONObject.NULL); moveTaskToBack(true) }
            "Given" -> reply(files.given())
            "GivenText" -> reply(files.givenText())
            "Choose" -> files.choose(::reply)
            "PastedFiles" -> reply(files.pasted())
            "TakeIn" -> files.import(args.getString(0), args.getString(1), ::reply)
            "HandOut" -> files.handOut(args.getString(0), args.getString(1), ::reply)
            "AtLogin", "Pressed", "Notify", "Withdraw", "Play" -> reply(JSONObject.NULL)
            else -> client.call(text)
        }
    }

    // Android 10 to 12. On newer phones the gesture dispatcher above calls back().
    @SuppressLint("GestureBackNavigation")
    @Suppress("OVERRIDE_DEPRECATION")
    override fun onBackPressed() = back()

    private fun back() {
        if (!ready || gone) {
            moveTaskToBack(true)
            return
        }
        web.evaluateJavascript("dispatchEvent(new Event('hilltop-back', {cancelable:true}))") {
            if (it != "false") moveTaskToBack(true)
        }
    }

    @Suppress("DEPRECATION")
    private fun insets() {
        var animating = false
        fun apply(w: WindowInsets) {
            if (!ready || gone) return
            val bars = if (Build.VERSION.SDK_INT >= 30)
                w.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
            else w.stableInsets
            val ime = if (Build.VERSION.SDK_INT >= 30) w.getInsets(WindowInsets.Type.ime()).bottom
                else w.systemWindowInsetBottom.takeIf { it > bars.bottom } ?: 0
            val d = resources.displayMetrics.density
            val json = JSONObject().put("left", bars.left / d).put("right", bars.right / d)
                .put("top", bars.top / d).put("bottom", bars.bottom / d).put("keyboard", ime / d)
                .put("scale", resources.configuration.fontScale)
            web.evaluateJavascript("dispatchEvent(new CustomEvent('hilltop-metrics',{detail:$json}))", null)
        }
        web.setOnApplyWindowInsetsListener { _, w ->
            if (!animating) apply(w)
            if (Build.VERSION.SDK_INT >= 30) WindowInsets.CONSUMED else w.consumeSystemWindowInsets()
        }
        if (Build.VERSION.SDK_INT >= 30) {
            web.setWindowInsetsAnimationCallback(object : WindowInsetsAnimation.Callback(DISPATCH_MODE_STOP) {
                override fun onPrepare(animation: WindowInsetsAnimation) { animating = true }
                override fun onProgress(w: WindowInsets, animations: MutableList<WindowInsetsAnimation>): WindowInsets {
                    apply(w)
                    return w
                }
                override fun onEnd(animation: WindowInsetsAnimation) {
                    animating = false
                    web.requestApplyInsets()
                }
            })
        }
    }

    override fun onConfigurationChanged(config: Configuration) {
        super.onConfigurationChanged(config)
        web.settings.textZoom = 100
        web.requestApplyInsets()
    }

    override fun onStart() {
        super.onStart()
        client.start()
        started = true
        deliver()
        web.onResume()
        event("front", true)
    }

    override fun onPause() {
        // WebView doesn't navigate when the user presses Home. Flush the
        // page's pending draft through the same hook used when closing it.
        if (ready && !gone) web.evaluateJavascript("dispatchEvent(new Event('pagehide'))", null)
        super.onPause()
    }

    override fun onStop() {
        started = false
        event("front", false)
        if (!gone) web.onPause()
        client.stop()
        super.onStop()
    }

    override fun onDestroy() {
        client.page = null
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
        super.onDestroy()
    }
}
