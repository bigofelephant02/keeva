package tech.taicheng.keelune

import java.util.concurrent.atomic.AtomicBoolean

internal class AutofillPendingRequestState(
    private val scheduler: CacheIdleScheduler = HandlerCacheIdleScheduler(),
    private val parkTimeoutMs: Long = PARK_TIMEOUT_MS,
    private val onNotify: (((Boolean) -> Unit)?) -> Unit,
) {
    enum class ExitDisposition {
        UNKNOWN,
        DONE,
        NON_REUSABLE,
    }

    private val lock = Any()
    private var parkGeneration: Long = 0L
    private var requestEpoch: Long = 0L
    private var cancelled: Boolean = false
    private var completionInFlight: Boolean = false
    private var detached: Boolean = false
    private var pendingTimeoutTask: Runnable? = null

    var hasPending: Boolean = true
        private set
    var exitDisposition: ExitDisposition = ExitDisposition.UNKNOWN
        private set
    var parkConfirmed: Boolean = false
        private set

    fun currentMapOrNull(readMap: () -> Map<String, Any?>?): Map<String, Any?>? =
        synchronized(lock) { if (hasPending) readMap() else null }

    fun pendingRequestResponse(
        isFinishing: Boolean,
        isDestroyed: Boolean,
        readMap: () -> Map<String, Any?>?,
    ): Map<String, Any?>? {
        if (isFinishing || isDestroyed) return null
        return synchronized(lock) {
            if (hasPending) {
                val map = readMap() ?: return@synchronized null
                val mode = map["mode"] as? String
                if (mode.isNullOrEmpty()) return@synchronized null
                map + (KEY_STATE to STATE_ACTIVE)
            } else if (exitDisposition == ExitDisposition.DONE) {
                mapOf(KEY_STATE to STATE_PARKED)
            } else {
                null
            }
        }
    }

    fun beginCompleteAttempt(): Long? = synchronized(lock) {
        if (!hasPending || cancelled || exitDisposition == ExitDisposition.DONE || completionInFlight) {
            null
        } else {
            completionInFlight = true
            requestEpoch
        }
    }

    fun finishCompleteAttempt(expectedEpoch: Long, canSettle: Boolean): Boolean = synchronized(lock) {
        completionInFlight = false
        canSettle &&
            hasPending &&
            !cancelled &&
            exitDisposition != ExitDisposition.DONE &&
            requestEpoch == expectedEpoch
    }

    fun onNewRequest() {
        val taskToCancel: Runnable?
        synchronized(lock) {
            taskToCancel = pendingTimeoutTask
            pendingTimeoutTask = null
            parkGeneration += 1
            requestEpoch += 1
            cancelled = false
            completionInFlight = false
            detached = false
            hasPending = true
            exitDisposition = ExitDisposition.UNKNOWN
            parkConfirmed = false
        }
        taskToCancel?.let(scheduler::cancel)
        onNotify(null)
    }

    fun markDoneAndNotifyPark(onFinish: () -> Unit = {}) {
        val expectedGeneration: Long
        val prevTask: Runnable?
        val alreadyDetached: Boolean
        synchronized(lock) {
            prevTask = pendingTimeoutTask
            pendingTimeoutTask = null
            parkGeneration += 1
            expectedGeneration = parkGeneration
            completionInFlight = false
            hasPending = false
            exitDisposition = ExitDisposition.DONE
            parkConfirmed = false
            alreadyDetached = detached
        }
        prevTask?.let(scheduler::cancel)

        val finishGate = AtomicBoolean(false)
        fun finishOnce() {
            if (finishGate.compareAndSet(false, true)) {
                onFinish()
            }
        }
        if (alreadyDetached) {
            finishOnce()
            return
        }

        val timeoutTask = Runnable {
            val shouldFinish: Boolean
            synchronized(lock) {
                if (parkGeneration == expectedGeneration) {
                    parkGeneration += 1
                    pendingTimeoutTask = null
                    parkConfirmed = false
                    shouldFinish = true
                } else {
                    shouldFinish = false
                }
            }
            if (shouldFinish) {
                finishOnce()
            }
        }
        synchronized(lock) {
            pendingTimeoutTask = timeoutTask
        }
        scheduler.schedule(parkTimeoutMs, timeoutTask)

        onNotify { confirmed ->
            var shouldFinish = false
            var taskToCancel: Runnable? = null
            synchronized(lock) {
                if (parkGeneration == expectedGeneration &&
                    !detached &&
                    exitDisposition == ExitDisposition.DONE
                ) {
                    parkGeneration += 1
                    taskToCancel = pendingTimeoutTask
                    pendingTimeoutTask = null
                    parkConfirmed = confirmed
                    shouldFinish = true
                }
            }
            taskToCancel?.let(scheduler::cancel)
            if (shouldFinish) {
                finishOnce()
            }
        }
    }

    fun markNonReusable() {
        val taskToCancel: Runnable?
        synchronized(lock) {
            taskToCancel = pendingTimeoutTask
            pendingTimeoutTask = null
            parkGeneration += 1
            exitDisposition = ExitDisposition.NON_REUSABLE
            parkConfirmed = false
        }
        taskToCancel?.let(scheduler::cancel)
    }

    fun markCancelled() {
        val taskToCancel: Runnable?
        synchronized(lock) {
            taskToCancel = pendingTimeoutTask
            pendingTimeoutTask = null
            parkGeneration += 1
            requestEpoch += 1
            cancelled = true
            completionInFlight = false
            hasPending = false
            exitDisposition = ExitDisposition.NON_REUSABLE
            parkConfirmed = false
        }
        taskToCancel?.let(scheduler::cancel)
    }

    fun onDetached() {
        val taskToCancel: Runnable?
        synchronized(lock) {
            taskToCancel = pendingTimeoutTask
            pendingTimeoutTask = null
            parkGeneration += 1
            completionInFlight = false
            detached = true
        }
        taskToCancel?.let(scheduler::cancel)
    }

    fun isReusableOnDestroy(isFinishing: Boolean): Boolean =
        synchronized(lock) {
            isFinishing && exitDisposition == ExitDisposition.DONE && parkConfirmed
        }

    companion object {
        const val PARK_TIMEOUT_MS = 250L
        const val KEY_STATE = "state"
        const val STATE_ACTIVE = "active"
        const val STATE_PARKED = "parked"
    }
}
