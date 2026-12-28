package com.opentangle.hilltop

import android.Manifest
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
import android.provider.Settings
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
import org.json.JSONArray
import org.json.JSONObject

class MainActivity : Activity() {
    private val client get() = application as Client
    private val video = Video(this)
    private val files by lazy { Files(this, client) }
    private lateinit var web: WebView
    private var invitation = ""
    private var gone = false
    private var ready = false
    private var sending = true
    private var transferring = false
    private val busy get() = files.busy || sending || transferring
    private var leftWhileBusy = false
    private var started = false
    private var shared: Set<String>? = null
    private var pressed = JSONArray()
    private val notices get() = client.notices

    // Page admits only our packaged scripts. Only the main frame can make calls.
    @SuppressLint("SetJavaScriptEnabled")
    @Suppress("DEPRECATION")
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state == null) take(intent) else {
            files.restore(state)
            pressed = JSONArray(state.getString("pressed", "[]"))
        }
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
            domStorageEnabled = true
            // The player only enters the document after a tap.
            mediaPlaybackRequiresUserGesture = false
            allowFileAccess = false
            allowContentAccess = false
            textZoom = 100
        }
        web.webChromeClient = video
        web.webViewClient = Page(client, ::open) {
            gone = true
            client.page = null
            recreate()
        }
        // Older providers can send messages but lack the shared screens'
        // array methods (toSorted and toReversed arrived in Chromium 110).
        val version = WebView.getCurrentWebViewPackage()?.versionName?.substringBefore('.')?.toIntOrNull()
        if ((version == null || version >= 110) && WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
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
        state.putString("pressed", pressed.toString())
        super.onSaveInstanceState(state)
    }

    @Suppress("OVERRIDE_DEPRECATION")
    override fun onActivityResult(request: Int, status: Int, intent: Intent?) {
        super.onActivityResult(request, status, intent)
        files.result(request, status, intent)
    }

    private fun take(intent: Intent) {
        if (intent.action == "open") {
            val chat = intent.getStringExtra("chat") ?: return
            pressed.put(JSONObject().put("chat", chat).put("thread", intent.getStringExtra("thread")))
            if (started && ready) event("pressed", true)
        }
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

    private fun askForNotices(fromSettings: Boolean) {
        val preferences = getSharedPreferences("notifications", MODE_PRIVATE)
        if (Build.VERSION.SDK_INT >= 33 && !notices.enabled && !preferences.getBoolean("asked", false)) {
            preferences.edit().putBoolean("asked", true).apply()
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        } else if (fromSettings) startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
    }

    override fun onPostResume() {
        super.onPostResume()
        Push.update(client)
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
            "Choose" -> files.choose(args.optString(0, "Files"), ::reply)
            "PastedFiles" -> reply(files.pasted())
            "TakeIn" -> files.import(args.getString(0), args.getString(1), ::reply)
            "HandOut" -> files.handOut(args.getString(0), args.getString(1), ::reply)
            "Pressed" -> { reply(pressed); pressed = JSONArray() }
            "Notify" -> {
                notices.show(args.getString(0), args.getString(2), args.optJSONObject(5),
                    args.getString(3), args.getString(4), args.getString(1))
                reply(JSONObject.NULL)
            }
            "Withdraw" -> {
                if (args.length() == 2) notices.removeDeleted(args.getString(0), JSONArray().put(args.getString(1)))
                else notices.withdraw(args.getString(0))
                reply(JSONObject.NULL)
            }
            "Play" -> { notices.play(args.getString(0)); reply(JSONObject.NULL) }
            "NotificationSettings" -> { askForNotices(true); reply(JSONObject.NULL) }
            "Transferring" -> transferring = args.getBoolean(0)
            "Chats" -> {
                // Match the iPhone. Skip the initial list. Ask on a new shared chat.
                val now = args.getJSONArray(0)
                val ids = (0 until now.length()).map { now.getString(it) }.toSet()
                shared?.let { if (!it.containsAll(ids)) askForNotices(false) }
                shared = ids
                sending = args.getBoolean(2)
                notices.counts(args.getJSONObject(1))
                reply(JSONObject.NULL)
            }
            "ForgetFiles" -> { notices.clear(); client.call(text) }
            "AtLogin" -> reply(JSONObject.NULL)
            "RestartToUpdate" -> { reply(JSONObject.NULL); Updates.install(this, client) }
            else -> client.call(text)
        }
    }

    // Android 10 to 12. On newer phones the gesture dispatcher above calls back().
    @SuppressLint("GestureBackNavigation")
    @Suppress("OVERRIDE_DEPRECATION")
    override fun onBackPressed() = back()

    private fun back() {
        if (video.leave()) return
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
        if (ready && pressed.length() > 0) event("pressed", true)
        deliver()
        web.onResume()
        event("front", true)
    }

    override fun onResume() {
        super.onResume()
        Updates.onResume(this, client)
    }

    override fun onPause() {
        // An import can finish during the animation back to Home.
        leftWhileBusy = busy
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
        // Pickers and the share sheet stop us too. Wait for a later departure.
        if (!isChangingConfigurations && !leftWhileBusy && !busy) Updates.installInBackground(this, client)
        super.onStop()
    }

    override fun onDestroy() {
        video.leave()
        client.page = null
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
        super.onDestroy()
    }
}
