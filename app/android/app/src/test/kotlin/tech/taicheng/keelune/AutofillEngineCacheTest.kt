package tech.taicheng.keelune

import android.content.ComponentCallbacks2
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class AutofillEngineCacheTest {
    private class FakeEngineHandle(val id: Int) : CachedEngineHandle {
        var destroyed = false
            private set

        override fun destroy() {
            destroyed = true
        }
    }

    private class FakeIdleScheduler : CacheIdleScheduler {
        private data class ScheduledTask(val runAtMs: Long, val task: Runnable)

        var nowMs: Long = 1_000L
        private var pending: ScheduledTask? = null
        var scheduleCalls = 0
        var cancelCalls = 0

        override fun schedule(delayMs: Long, task: Runnable) {
            scheduleCalls += 1
            pending = ScheduledTask(nowMs + delayMs, task)
        }

        override fun cancel(task: Runnable) {
            if (pending?.task === task) {
                cancelCalls += 1
                pending = null
            }
        }

        fun advanceBy(deltaMs: Long) {
            nowMs += deltaMs
            val current = pending ?: return
            if (nowMs >= current.runAtMs) {
                pending = null
                current.task.run()
            }
        }

        fun hasPending(): Boolean = pending != null
    }

    private class FakeSignalRegistrar : CacheSystemSignalRegistrar {
        var registered = false
            private set
        var registerCount = 0
        var unregisterCount = 0
        private var callbacks: CacheSystemCallbacks? = null

        override fun register(callbacks: CacheSystemCallbacks) {
            registered = true
            registerCount += 1
            this.callbacks = callbacks
        }

        override fun unregister() {
            if (registered) {
                registered = false
                unregisterCount += 1
                callbacks = null
            }
        }

        fun dispatchTrim(level: Int) {
            callbacks?.onTrimMemory(level)
        }

        fun dispatchLowMemory() {
            callbacks?.onLowMemory()
        }

        fun dispatchScreenOff() {
            callbacks?.onScreenOff()
        }
    }

    @Test
    fun reusesSingleEngineOnDoneExitAndEvictsAfter60SecondIdleTtl() {
        val scheduler = FakeIdleScheduler()
        val signals = FakeSignalRegistrar()
        val created = mutableListOf<FakeEngineHandle>()
        val cache = AutofillEngineCache(
            idleTtlMs = 60_000L,
            scheduler = scheduler,
            signalRegistrar = signals,
        )

        val first = cache.acquire { FakeEngineHandle(1).also(created::add) }
        assertFalse(first.isWarm)
        assertEquals(1, created.size)
        assertTrue(signals.registered)

        // Activity finishes with "done": keeps engine warm for 60s.
        cache.release(first.lease, reusable = true)
        assertFalse(created[0].destroyed)
        assertTrue(scheduler.hasPending())

        // At 59,999ms engine is still warm.
        scheduler.advanceBy(59_999L)
        assertFalse(created[0].destroyed)
        assertTrue(scheduler.hasPending())

        // Second Activity acquires within TTL -> cancels idle timer and reuses same handle.
        val second = cache.acquire { FakeEngineHandle(2).also(created::add) }
        assertTrue(second.isWarm)
        assertSame(first.handle, second.handle)
        assertEquals(1, created.size)
        assertFalse(scheduler.hasPending())

        // Release reusable again -> new 60s TTL countdown starts.
        cache.release(second.lease, reusable = true)
        scheduler.advanceBy(59_999L)
        assertFalse(created[0].destroyed)

        // Crossing 60,000ms evicts, destroys engine, and unregisters signals.
        scheduler.advanceBy(1L)
        assertTrue(created[0].destroyed)
        assertFalse(signals.registered)

        // Next acquire allocates a brand-new engine.
        val third = cache.acquire { FakeEngineHandle(3).also(created::add) }
        assertFalse(third.isWarm)
        assertNotSame(first.handle, third.handle)
        assertEquals(2, created.size)
        assertFalse(created[1].destroyed)
        cache.release(third.lease, reusable = false)
        assertTrue(created[1].destroyed)
    }

    @Test
    fun nonReusableExitEvictsAndDestroysImmediately() {
        val scheduler = FakeIdleScheduler()
        val signals = FakeSignalRegistrar()
        val created = mutableListOf<FakeEngineHandle>()
        val cache = AutofillEngineCache(
            idleTtlMs = 60_000L,
            scheduler = scheduler,
            signalRegistrar = signals,
        )

        // Cancel / Locked / failure exit must not stay cached.
        val lease1 = cache.acquire { FakeEngineHandle(1).also(created::add) }
        cache.release(lease1.lease, reusable = false)
        assertTrue(created[0].destroyed)
        assertFalse(scheduler.hasPending())
        assertFalse(signals.registered)

        // Overlapping retire() (e.g., inside cancelFill before Activity.onDestroy) prevents reuse.
        val lease2 = cache.acquire { FakeEngineHandle(2).also(created::add) }
        cache.retire(lease2.lease)
        assertFalse(created[1].destroyed) // Still attached until Activity #2 finishes onDestroy.

        val lease3 = cache.acquire { FakeEngineHandle(3).also(created::add) }
        assertFalse(lease3.isWarm)
        assertNotSame(lease2.handle, lease3.handle)

        // Now retired lease2 finishes onDestroy -> destroys E2 without disturbing E3.
        cache.release(lease2.lease, reusable = true)
        assertTrue(created[1].destroyed)
        assertFalse(created[2].destroyed)
        cache.release(lease3.lease, reusable = false)
        assertTrue(created[2].destroyed)
    }

    @Test
    fun trimMemoryUiHiddenLowMemoryAndScreenOffEvictIdleEngineImmediately() {
        val scheduler = FakeIdleScheduler()
        val signals = FakeSignalRegistrar()
        val created = mutableListOf<FakeEngineHandle>()
        val cache = AutofillEngineCache(
            idleTtlMs = 60_000L,
            scheduler = scheduler,
            signalRegistrar = signals,
        )

        // Below TRIM_MEMORY_UI_HIDDEN must NOT evict idle cached engine.
        val a1 = cache.acquire { FakeEngineHandle(1).also(created::add) }
        cache.release(a1.lease, reusable = true)
        signals.dispatchTrim(ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN - 1)
        assertFalse(created[0].destroyed)
        assertTrue(scheduler.hasPending())

        // TRIM_MEMORY_UI_HIDDEN (>= UI_HIDDEN) immediately evicts idle engine.
        signals.dispatchTrim(ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN)
        assertTrue(created[0].destroyed)
        assertFalse(scheduler.hasPending())
        assertFalse(signals.registered)

        // onLowMemory immediately evicts idle engine.
        val a2 = cache.acquire { FakeEngineHandle(2).also(created::add) }
        cache.release(a2.lease, reusable = true)
        signals.dispatchLowMemory()
        assertTrue(created[1].destroyed)
        assertFalse(signals.registered)

        // ACTION_SCREEN_OFF immediately evicts idle engine.
        val a3 = cache.acquire { FakeEngineHandle(3).also(created::add) }
        cache.release(a3.lease, reusable = true)
        signals.dispatchScreenOff()
        assertTrue(created[2].destroyed)
        assertFalse(signals.registered)

        // Signal firing while engine is active defers eviction to release (even if reusable=true).
        val active = cache.acquire { FakeEngineHandle(4).also(created::add) }
        signals.dispatchScreenOff()
        assertFalse(created[3].destroyed)
        cache.release(active.lease, reusable = true)
        assertTrue(created[3].destroyed)
        assertFalse(signals.registered)
    }

    @Test
    fun activeAcquireAllocatesNewEngineAndLateOldReleaseDoesNotDestroyNewCurrent() {
        val scheduler = FakeIdleScheduler()
        val signals = FakeSignalRegistrar()
        val created = mutableListOf<FakeEngineHandle>()
        val cache = AutofillEngineCache(
            idleTtlMs = 60_000L,
            scheduler = scheduler,
            signalRegistrar = signals,
        )

        val lease1 = cache.acquire { FakeEngineHandle(1).also(created::add) }
        // Activity 1 is STILL active (currentLease != null): Activity 2 must NOT share Activity 1's engine.
        val lease2 = cache.acquire { FakeEngineHandle(2).also(created::add) }
        assertFalse(lease2.isWarm)
        assertNotSame(lease1.handle, lease2.handle)
        assertEquals(2, created.size)
        // Old handle stays alive until old Activity finishes detaching.
        assertFalse(created[0].destroyed)
        assertFalse(created[1].destroyed)

        // Late old release (even with reusable=true) destroys ONLY retired handle 1, never current handle 2.
        cache.release(lease1.lease, reusable = true)
        assertTrue(created[0].destroyed)
        assertFalse(created[1].destroyed)
        assertFalse(scheduler.hasPending())
        assertTrue(signals.registered)

        // Idle-success release of current lease 2 caches handle 2 for warm reuse.
        cache.release(lease2.lease, reusable = true)
        assertFalse(created[1].destroyed)
        assertTrue(scheduler.hasPending())

        val lease3 = cache.acquire { FakeEngineHandle(3).also(created::add) }
        assertTrue(lease3.isWarm)
        assertSame(lease2.handle, lease3.handle)
        assertEquals(2, created.size)
        cache.release(lease3.lease, reusable = false)
        assertTrue(created[1].destroyed)
        assertFalse(signals.registered)
    }

    @Test
    fun engineDestroyAlwaysDispatchesThroughMainDispatcherEvenWhenTriggeredOffMainThread() {
        val scheduler = FakeIdleScheduler()
        val signals = FakeSignalRegistrar()
        val queuedDestroy = ArrayDeque<Runnable>()
        val created = mutableListOf<FakeEngineHandle>()
        val cache = AutofillEngineCache(
            idleTtlMs = 60_000L,
            scheduler = scheduler,
            signalRegistrar = signals,
            mainDispatcher = { task -> queuedDestroy.addLast(task) },
        )

        val lease = cache.acquire { FakeEngineHandle(1).also(created::add) }
        cache.release(lease.lease, reusable = true)
        signals.dispatchScreenOff()

        // Destruction was queued on mainDispatcher rather than executing directly on caller thread.
        assertFalse(created[0].destroyed)
        assertEquals(1, queuedDestroy.size)

        while (queuedDestroy.isNotEmpty()) {
            queuedDestroy.removeFirst().run()
        }
        assertTrue(created[0].destroyed)
    }
}
