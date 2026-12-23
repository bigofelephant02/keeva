package tech.taicheng.keeva

import android.content.BroadcastReceiver
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import java.util.concurrent.atomic.AtomicBoolean

internal fun defaultMainDispatcher(): (Runnable) -> Unit {
    val mainLooper = Looper.getMainLooper() ?: return { runnable -> runnable.run() }
    val handler = Handler(mainLooper)
    return { runnable ->
        if (Looper.myLooper() === mainLooper) {
            runnable.run()
        } else {
            handler.post(runnable)
        }
    }
}

internal interface CachedEngineHandle {
    fun destroy()
}

internal class AndroidFlutterEngineHandle(
    val engine: FlutterEngine,
    private val mainDispatcher: (Runnable) -> Unit = defaultMainDispatcher(),
) : CachedEngineHandle {
    private val destroyed = AtomicBoolean(false)

    override fun destroy() {
        if (!destroyed.compareAndSet(false, true)) return
        mainDispatcher(Runnable { runCatching { engine.destroy() } })
    }
}

internal interface CacheIdleScheduler {
    fun schedule(delayMs: Long, task: Runnable)
    fun cancel(task: Runnable)
}

internal class HandlerCacheIdleScheduler(
    private val handler: Handler = Handler(Looper.getMainLooper()),
) : CacheIdleScheduler {
    override fun schedule(delayMs: Long, task: Runnable) {
        handler.postDelayed(task, delayMs)
    }

    override fun cancel(task: Runnable) {
        handler.removeCallbacks(task)
    }
}

internal interface CacheSystemCallbacks {
    fun onTrimMemory(level: Int)
    fun onLowMemory()
    fun onScreenOff()
}

internal interface CacheSystemSignalRegistrar {
    fun register(callbacks: CacheSystemCallbacks)
    fun unregister()
}

internal class AndroidCacheSystemSignalRegistrar(
    private val appContext: Context,
) : CacheSystemSignalRegistrar {
    private var registeredCallbacks: ComponentCallbacks2? = null
    private var screenOffReceiver: BroadcastReceiver? = null

    override fun register(callbacks: CacheSystemCallbacks) {
        if (registeredCallbacks == null) {
            val componentCallbacks = object : ComponentCallbacks2 {
                override fun onTrimMemory(level: Int) {
                    callbacks.onTrimMemory(level)
                }

                override fun onConfigurationChanged(newConfig: Configuration) = Unit

                @Deprecated("Deprecated in Java")
                override fun onLowMemory() {
                    callbacks.onLowMemory()
                }
            }
            appContext.registerComponentCallbacks(componentCallbacks)
            registeredCallbacks = componentCallbacks
        }
        if (screenOffReceiver == null) {
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    if (intent?.action == Intent.ACTION_SCREEN_OFF) {
                        callbacks.onScreenOff()
                    }
                }
            }
            registerNotExportedReceiver(
                appContext,
                receiver,
                IntentFilter(Intent.ACTION_SCREEN_OFF),
            )
            screenOffReceiver = receiver
        }
    }

    override fun unregister() {
        registeredCallbacks?.let { cb ->
            appContext.unregisterComponentCallbacks(cb)
            registeredCallbacks = null
        }
        screenOffReceiver?.let { receiver ->
            try {
                appContext.unregisterReceiver(receiver)
            } catch (_: IllegalArgumentException) {
                // Receiver already unregistered by host context.
            }
            screenOffReceiver = null
        }
    }
}
