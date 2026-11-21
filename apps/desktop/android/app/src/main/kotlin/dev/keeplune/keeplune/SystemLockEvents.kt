package dev.keeplune.keeplune

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/** Observes the device independently of the Flutter presentation subscription. */
internal object SystemLockEvents {
    private const val channelName = "dev.keeplune/session-lock"
    private var registered = false
    private var listening: EventChannel.EventSink? = null
    private var binding: EventChannel? = null
    private var pending: Boolean? = null
    private external fun retireSessions(): Int

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) retire()
        }
    }

    fun start(context: Context) {
        if (registered) return
        val application = context.applicationContext
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
        registered = try {
            if (Build.VERSION.SDK_INT >= 33) {
                application.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                application.registerReceiver(receiver, filter)
            }
            true
        } catch (_: RuntimeException) {
            false
        }
    }

    fun observeDevice(context: Context) {
        val power = context.getSystemService(PowerManager::class.java)
        val keyguard = context.getSystemService(KeyguardManager::class.java)
        if (power?.isInteractive == false || keyguard?.isDeviceLocked == true) retire()
    }

    fun bind(messenger: BinaryMessenger): EventChannel {
        binding?.let(::unbind)
        val channel = EventChannel(messenger, channelName)
        binding = channel
        channel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                if (binding !== channel) return
                if (!registered) {
                    events.error("system_lock_unavailable", null, null)
                    return
                }
                listening = events
                pending?.let(::publish)
            }

            override fun onCancel(arguments: Any?) {
                if (binding === channel) listening = null
            }
        })
        return channel
    }

    fun unbind(channel: EventChannel) {
        if (binding !== channel) return
        channel.setStreamHandler(null)
        listening = null
        binding = null
    }

    private fun retire() {
        val confirmed = try {
            System.loadLibrary("keeplune_android_bridge")
            retireSessions() == 0
        } catch (_: LinkageError) {
            false
        }
        publish(confirmed)
    }

    private fun publish(confirmed: Boolean) {
        val events = listening
        pending = if (events == null || !confirmed) confirmed else null
        if (events == null) return
        if (confirmed) events.success(null)
        else events.error("vault_revocation_unconfirmed", null, null)
    }
}
