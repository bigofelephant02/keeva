package dev.keeplune.keeplune

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import io.flutter.plugin.common.EventChannel

internal class SessionLockEvents(
    private val context: Context,
    private val channel: EventChannel,
) : EventChannel.StreamHandler {
    private var sink: EventChannel.EventSink? = null
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) sink?.success(null)
        }
    }

    init {
        channel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        val keyguard = checkNotNull(context.getSystemService(KeyguardManager::class.java)) {
            "System lock state provider is unavailable"
        }
        val locked = keyguard.isDeviceLocked
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(screenOff, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(screenOff, filter)
        }
        sink = events
        if (locked) events.success(null) else reportIfLocked()
    }

    fun reportIfLocked() {
        val events = sink ?: return
        val locked = try {
            context.getSystemService(KeyguardManager::class.java)?.isDeviceLocked
        } catch (_: RuntimeException) {
            null
        }
        when (locked) {
            true -> events.success(null)
            false -> Unit
            null -> events.error("session_lock_unavailable", null, null)
        }
    }

    override fun onCancel(arguments: Any?) {
        if (sink == null) return
        sink = null
        context.unregisterReceiver(screenOff)
    }

    fun dispose() {
        onCancel(null)
        channel.setStreamHandler(null)
    }
}
