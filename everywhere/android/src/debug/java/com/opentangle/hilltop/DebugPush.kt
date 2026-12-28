package com.opentangle.hilltop

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

// adb supplies the same two data fields as Firebase, on a test phone only.
class DebugPush : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val sync = intent.getStringExtra("sync")
        if (intent.getBooleanExtra("register", false)) Push.register(context, "emulator-hilltop-test")
        else Push.receive(context, sync, intent.getStringExtra("t"), sync == null)
    }
}
