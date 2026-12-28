package com.opentangle.hilltop

import android.app.Activity
import android.os.Build
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.WebChromeClient

// WebView hands both file videos and a player's full-screen view to the host.
class Video(private val screen: Activity) : WebChromeClient() {
    private var full: View? = null
    private var callback: CustomViewCallback? = null
    private val window get() = screen.window
    private var before = 0

    @Suppress("DEPRECATION")
    override fun onShowCustomView(view: View, done: CustomViewCallback) {
        if (full != null) {
            done.onCustomViewHidden()
            return
        }
        full = view
        callback = done
        screen.addContentView(view, ViewGroup.LayoutParams(-1, -1))
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                before = systemBarsBehavior
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                hide(WindowInsets.Type.systemBars())
            }
        } else {
            before = window.decorView.systemUiVisibility
            window.decorView.systemUiVisibility = before or View.SYSTEM_UI_FLAG_FULLSCREEN or
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
        }
    }

    override fun onHideCustomView() { leave() }

    @Suppress("DEPRECATION")
    fun leave(): Boolean {
        val video = full ?: return false
        full = null
        (video.parent as? ViewGroup)?.removeView(video)
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                systemBarsBehavior = before
                show(WindowInsets.Type.systemBars())
            }
        } else window.decorView.systemUiVisibility = before
        callback?.onCustomViewHidden()
        callback = null
        return true
    }
}
