package tech.taicheng.keeva

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import androidx.annotation.RequiresApi
import java.util.concurrent.atomic.AtomicBoolean

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private object Api33BroadcastRegistration {
    fun registerNotExported(
        context: Context,
        receiver: BroadcastReceiver,
        filter: IntentFilter,
    ) {
        context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
    }
}

@SuppressLint("UnspecifiedRegisterReceiverFlag")
internal fun registerNotExportedReceiver(
    context: Context,
    receiver: BroadcastReceiver,
    filter: IntentFilter,
) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        Api33BroadcastRegistration.registerNotExported(context, receiver, filter)
    } else {
        context.registerReceiver(receiver, filter)
    }
}

internal interface BroadcastRegistrar {
    fun register(receiver: BroadcastReceiver, filter: IntentFilter)
    fun unregister(receiver: BroadcastReceiver)
}

internal class AndroidBroadcastRegistrar(
    private val context: Context,
) : BroadcastRegistrar {
    override fun register(receiver: BroadcastReceiver, filter: IntentFilter) {
        registerNotExportedReceiver(context, receiver, filter)
    }

    override fun unregister(receiver: BroadcastReceiver) {
        context.unregisterReceiver(receiver)
    }
}

internal class SystemEventMonitor internal constructor(
    private val registrar: BroadcastRegistrar,
    private val emitEvent: (String) -> Unit,
) : AutoCloseable {
    constructor(
        context: Context,
        emitEvent: (String) -> Unit,
    ) : this(AndroidBroadcastRegistrar(context), emitEvent)

    private val closed = AtomicBoolean(false)

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            handleBroadcastAction(intent?.action)
        }
    }

    init {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
        }
        registrar.register(receiver, filter)
    }

    internal fun handleBroadcastAction(action: String?) {
        if (closed.get()) return
        when (action) {
            Intent.ACTION_SCREEN_OFF -> emitEvent("screenLocked")
            Intent.ACTION_SCREEN_ON -> emitEvent("didWake")
        }
    }

    fun onResume(isDeviceLocked: Boolean) {
        if (closed.get()) return
        if (isDeviceLocked) {
            emitEvent("screenLocked")
        }
        emitEvent("appActivated")
    }

    fun onStop() {
        if (closed.get()) return
        emitEvent("appDeactivated")
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        try {
            registrar.unregister(receiver)
        } catch (_: IllegalArgumentException) {
            // Receiver was already unregistered by the host context.
        }
    }
}
