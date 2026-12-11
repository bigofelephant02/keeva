package tech.taicheng.keelune

import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.WeakHashMap
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Tracks the active host wiring owning a given [BinaryMessenger] so an old Activity's
 * late `onDestroy()` / `detachChannels()` cannot wipe out a newer Activity's live channels
 * when reusing a cached `FlutterEngine`.
 */
internal class ChannelOwnerRegistry {
    private val owners = WeakHashMap<Any, WeakReference<Any>>()

    @Synchronized
    fun claim(messenger: Any, owner: Any) {
        owners[messenger] = WeakReference(owner)
    }

    @Synchronized
    fun isOwner(messenger: Any, owner: Any): Boolean =
        owners[messenger]?.get() === owner

    @Synchronized
    fun releaseIfOwner(messenger: Any, owner: Any): Boolean {
        if (owners[messenger]?.get() !== owner) {
            return false
        }
        owners.remove(messenger)
        return true
    }

    companion object {
        val shared = ChannelOwnerRegistry()
    }
}

/**
 * In-process fan-out of `stateChanged`. Each Flutter engine in this process
 * (MainActivity, AutofillActivity) registers its channel handler. A `stateChanged`
 * call from one engine is delivered to every other registered engine.
 */
internal class StateChangeNotifier {
    private val handlers = CopyOnWriteArraySet<PlatformChannelHandler>()

    fun register(handler: PlatformChannelHandler) {
        handlers.add(handler)
    }

    fun unregister(handler: PlatformChannelHandler) {
        handlers.remove(handler)
    }

    /** Must run on the main thread: it completes event sinks of other engines. */
    fun notifyOthers(source: PlatformChannelHandler?) {
        for (handler in handlers) {
            if (handler !== source) handler.emitStateChanged()
        }
    }

    companion object {
        val shared = StateChangeNotifier()
    }
}

/**
 * Dispatches `pendingFillRequestChanged` over the system fill `MethodChannel` and reports
 * park acknowledgment callbacks.
 */
internal class SystemFillNotifier {
    private var channel: MethodChannel? = null
    private val pendingAcks = LinkedHashSet<(Boolean) -> Unit>()

    fun attach(methodChannel: MethodChannel) {
        detach()
        channel = methodChannel
    }

    fun notifyPendingFillRequestChanged(onAck: ((Boolean) -> Unit)? = null) {
        val current = channel
        if (onAck == null) {
            current?.invokeMethod(SystemFillBridgeHandler.METHOD_PENDING_FILL_REQUEST_CHANGED, null)
            return
        }
        val settled = AtomicBoolean(false)
        lateinit var ackCallback: (Boolean) -> Unit
        ackCallback = { confirmed ->
            if (settled.compareAndSet(false, true)) {
                synchronized(pendingAcks) {
                    pendingAcks.remove(ackCallback)
                }
                onAck(confirmed)
            }
        }
        if (current == null) {
            ackCallback(false)
            return
        }
        synchronized(pendingAcks) {
            pendingAcks.add(ackCallback)
        }
        try {
            current.invokeMethod(
                SystemFillBridgeHandler.METHOD_PENDING_FILL_REQUEST_CHANGED,
                null,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        ackCallback(result == true)
                    }

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?,
                    ) {
                        ackCallback(false)
                    }

                    override fun notImplemented() {
                        ackCallback(false)
                    }
                },
            )
        } catch (_: Throwable) {
            ackCallback(false)
        }
    }

    fun detach() {
        val toFail: List<(Boolean) -> Unit>
        synchronized(pendingAcks) {
            toFail = pendingAcks.toList()
            pendingAcks.clear()
        }
        channel = null
        for (callback in toFail) {
            callback(false)
        }
    }
}
