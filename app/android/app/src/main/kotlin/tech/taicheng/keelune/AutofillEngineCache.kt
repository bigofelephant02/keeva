package tech.taicheng.keelune

import android.content.ComponentCallbacks2
import android.content.Context

internal class EngineLease internal constructor()

internal data class EngineAcquireResult(
    val handle: CachedEngineHandle,
    val lease: EngineLease,
    val isWarm: Boolean,
)

/**
 * Single-slot warm cache for `AutofillActivity`'s `FlutterEngine`.
 *
 * Holds no Activity references, no Intent projections, and no credentials.
 * Retains an engine only after a `"done"` exit for [idleTtlMs] (default 60s),
 * and evicts immediately on cancel/locked/failure exits, `onTrimMemory >= UI_HIDDEN`,
 * `onLowMemory`, or `ACTION_SCREEN_OFF`. All engine destructions execute on the main thread.
 */
internal class AutofillEngineCache(
    private val idleTtlMs: Long = DEFAULT_IDLE_TTL_MS,
    private val scheduler: CacheIdleScheduler = HandlerCacheIdleScheduler(),
    private val signalRegistrar: CacheSystemSignalRegistrar? = null,
    private val mainDispatcher: (Runnable) -> Unit = defaultMainDispatcher(),
) {
    private class CacheSlot(
        val handle: CachedEngineHandle,
        var currentLease: EngineLease?,
        var evictOnRelease: Boolean = false,
        var idleTask: Runnable? = null,
    )

    private val lock = Any()
    private var slot: CacheSlot? = null
    private val retiredHandles = HashMap<EngineLease, CachedEngineHandle>()
    private var signalsRegistered = false

    private val systemCallbacks = object : CacheSystemCallbacks {
        override fun onTrimMemory(level: Int) {
            this@AutofillEngineCache.onTrimMemory(level)
        }

        override fun onLowMemory() {
            this@AutofillEngineCache.onLowMemory()
        }

        override fun onScreenOff() {
            this@AutofillEngineCache.onScreenOff()
        }
    }

    private fun destroyHandle(handle: CachedEngineHandle?) {
        if (handle == null) return
        mainDispatcher(Runnable { handle.destroy() })
    }

    fun acquire(createHandle: () -> CachedEngineHandle): EngineAcquireResult {
        var shouldRegisterSignals = false
        var obsoleteSlotToRetire: CacheSlot? = null

        synchronized(lock) {
            val existing = slot
            if (existing != null) {
                existing.idleTask?.let { task ->
                    scheduler.cancel(task)
                    existing.idleTask = null
                }
                val activeLease = existing.currentLease
                if (activeLease != null || existing.evictOnRelease) {
                    if (activeLease != null) {
                        retiredHandles[activeLease] = existing.handle
                    } else {
                        obsoleteSlotToRetire = existing
                    }
                    slot = null
                } else {
                    // Only idle, non-tainted engines (currentLease == null && !evictOnRelease) can be reused.
                    val lease = EngineLease()
                    existing.currentLease = lease
                    existing.evictOnRelease = false
                    return EngineAcquireResult(
                        handle = existing.handle,
                        lease = lease,
                        isWarm = true,
                    )
                }
            }
            if (!signalsRegistered && signalRegistrar != null) {
                signalsRegistered = true
                shouldRegisterSignals = true
            }
        }

        destroyHandle(obsoleteSlotToRetire?.handle)
        if (shouldRegisterSignals) {
            signalRegistrar?.register(systemCallbacks)
        }

        val fresh = createHandle()
        val freshLease = EngineLease()
        var duplicateCreated = false
        synchronized(lock) {
            if (slot == null) {
                slot = CacheSlot(handle = fresh, currentLease = freshLease)
            } else {
                duplicateCreated = true
            }
        }
        if (duplicateCreated) {
            destroyHandle(fresh)
            return acquire(createHandle)
        }
        return EngineAcquireResult(
            handle = fresh,
            lease = freshLease,
            isWarm = false,
        )
    }

    /**
     * Detaches [lease] from the reusable cache slot while keeping its handle alive until
     * [release] runs after `FlutterFragment` finishes detaching.
     */
    fun retire(lease: EngineLease) {
        synchronized(lock) {
            val current = slot ?: return
            if (current.currentLease !== lease) return
            current.idleTask?.let { task ->
                scheduler.cancel(task)
                current.idleTask = null
            }
            retiredHandles[lease] = current.handle
            slot = null
        }
    }

    fun release(lease: EngineLease, reusable: Boolean) {
        var handleToDestroy: CachedEngineHandle? = null
        var shouldUnregister = false

        synchronized(lock) {
            val retired = retiredHandles.remove(lease)
            if (retired != null) {
                handleToDestroy = retired
                if (slot == null && retiredHandles.isEmpty() && signalsRegistered) {
                    signalsRegistered = false
                    shouldUnregister = true
                }
            } else {
                val current = slot ?: return
                if (current.currentLease !== lease) return
                current.currentLease = null
                if (!reusable || current.evictOnRelease || idleTtlMs <= 0L) {
                    current.idleTask?.let { scheduler.cancel(it) }
                    current.idleTask = null
                    slot = null
                    handleToDestroy = current.handle
                    if (retiredHandles.isEmpty() && signalsRegistered) {
                        signalsRegistered = false
                        shouldUnregister = true
                    }
                } else {
                    val task = Runnable { evictIdle(current) }
                    current.idleTask = task
                    scheduler.schedule(idleTtlMs, task)
                }
            }
        }

        if (shouldUnregister) {
            signalRegistrar?.unregister()
        }
        destroyHandle(handleToDestroy)
    }

    fun onTrimMemory(level: Int) {
        if (level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            evictOrMarkPending()
        }
    }

    fun onLowMemory() {
        evictOrMarkPending()
    }

    fun onScreenOff() {
        evictOrMarkPending()
    }

    private fun evictIdle(expectedSlot: CacheSlot) {
        var handleToDestroy: CachedEngineHandle? = null
        var shouldUnregister = false

        synchronized(lock) {
            val current = slot ?: return
            if (current !== expectedSlot || current.currentLease != null) return
            current.idleTask = null
            slot = null
            handleToDestroy = current.handle
            if (retiredHandles.isEmpty() && signalsRegistered) {
                signalsRegistered = false
                shouldUnregister = true
            }
        }

        if (shouldUnregister) {
            signalRegistrar?.unregister()
        }
        destroyHandle(handleToDestroy)
    }

    private fun evictOrMarkPending() {
        var handleToDestroy: CachedEngineHandle? = null
        var shouldUnregister = false

        synchronized(lock) {
            val current = slot ?: return
            if (current.currentLease == null) {
                current.idleTask?.let { scheduler.cancel(it) }
                current.idleTask = null
                slot = null
                handleToDestroy = current.handle
                if (retiredHandles.isEmpty() && signalsRegistered) {
                    signalsRegistered = false
                    shouldUnregister = true
                }
            } else {
                current.evictOnRelease = true
            }
        }

        if (shouldUnregister) {
            signalRegistrar?.unregister()
        }
        destroyHandle(handleToDestroy)
    }

    companion object {
        const val DEFAULT_IDLE_TTL_MS = 60_000L

        @Volatile
        private var instance: AutofillEngineCache? = null

        fun shared(context: Context): AutofillEngineCache {
            instance?.let { return it }
            return synchronized(this) {
                instance ?: AutofillEngineCache(
                    idleTtlMs = DEFAULT_IDLE_TTL_MS,
                    scheduler = HandlerCacheIdleScheduler(),
                    signalRegistrar = AndroidCacheSystemSignalRegistrar(context.applicationContext),
                    mainDispatcher = defaultMainDispatcher(),
                ).also { instance = it }
            }
        }
    }
}
