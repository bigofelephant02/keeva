package tech.taicheng.keeva

import android.os.Handler
import android.os.Looper
import android.security.keystore.UserNotAuthenticatedException
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.security.InvalidAlgorithmParameterException
import java.security.KeyStoreException
import java.security.ProviderException
import java.security.UnrecoverableEntryException
import java.util.concurrent.Executor
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

internal class SecureStoreException(
    val code: String,
    val systemError: Map<String, Any>? = null,
) : RuntimeException(code)

internal interface SecureStorePort {
    fun put(
        account: String,
        bytes: ByteArray,
        policy: String,
        prompt: String = "",
        callback: (Result<Unit>) -> Unit,
    )
    fun get(
        account: String,
        prompt: String,
        interactive: Boolean = true,
        callback: (Result<ByteArray>) -> Unit,
    )
    fun delete(account: String, callback: (Result<Unit>) -> Unit)
    fun list(callback: (Result<List<String>>) -> Unit)
    fun biometricCapability(callback: (Result<String>) -> Unit)

    /** Releases worker resources. The store accepts no calls afterwards. */
    fun close() {}
}

internal class SecureStoreOperationRunner(
    private val readExecutor: Executor,
    private val writeExecutor: Executor,
    private val mainDispatcher: (() -> Unit) -> Unit,
) {
    private val closed = AtomicBoolean(false)
    private val operationsMutex = Any()
    private val pendingOperations = LinkedHashSet<PendingOperation<*>>()
    private val aliasWriteExecutor = KeyedSerialExecutor(writeExecutor)

    val isClosed: Boolean
        get() = closed.get()

    inner class PendingOperation<T>(
        private val callback: (Result<T>) -> Unit,
        private val onAbandoned: () -> Unit = {},
    ) {
        private val settled = AtomicBoolean(false)
        private val abandoned = AtomicBoolean(false)
        private var biometricHandle: BiometricAuthHandle? = null

        fun isSettled(): Boolean = settled.get()

        fun abandon() {
            if (abandoned.compareAndSet(false, true)) {
                onAbandoned()
            }
        }

        fun setBiometricHandle(handle: BiometricAuthHandle) {
            var cancelNow = false
            synchronized(operationsMutex) {
                if (closed.get()) {
                    cancelNow = true
                } else if (!settled.get()) {
                    biometricHandle = handle
                }
            }
            if (cancelNow) {
                mainDispatcher { runCatching { handle.cancel() } }
            }
        }

        fun detachBiometricHandle(): BiometricAuthHandle? = synchronized(operationsMutex) {
            val handle = biometricHandle
            biometricHandle = null
            handle
        }

        fun settle(result: Result<T>) {
            if (result.isFailure) {
                abandon()
            }
            if (!settled.compareAndSet(false, true)) {
                (result.getOrNull() as? ByteArray)?.fill(0)
                return
            }
            synchronized(operationsMutex) {
                pendingOperations.remove(this)
                biometricHandle = null
            }
            deliver(callback, result)
        }

        fun settleCancelled() {
            settle(Result.failure(SecureStoreException("cancelled")))
        }
    }

    fun <T> submit(
        callback: (Result<T>) -> Unit,
        aliasKey: String? = null,
        onAbandoned: () -> Unit = {},
        block: (PendingOperation<T>) -> Unit,
    ) {
        val op = PendingOperation(callback, onAbandoned)
        val accepted = synchronized(operationsMutex) {
            if (closed.get()) {
                false
            } else {
                pendingOperations.add(op)
                true
            }
        }
        if (!accepted) {
            op.abandon()
            op.settleCancelled()
            return
        }
        executeWorker(op, aliasKey = aliasKey, onAbandoned = onAbandoned) {
            block(op)
        }
    }

    fun <T> executeWorker(
        op: PendingOperation<T>,
        aliasKey: String? = null,
        onAbandoned: () -> Unit = {},
        task: () -> Unit,
    ) {
        if (closed.get() || op.isSettled()) {
            op.abandon()
            onAbandoned()
            op.settleCancelled()
            return
        }
        try {
            val runner = Runnable {
                if (closed.get() || op.isSettled()) {
                    op.abandon()
                    onAbandoned()
                    op.settleCancelled()
                    return@Runnable
                }
                task()
            }
            if (aliasKey != null) {
                aliasWriteExecutor.execute(aliasKey, runner)
            } else {
                readExecutor.execute(runner)
            }
        } catch (_: RejectedExecutionException) {
            op.abandon()
            onAbandoned()
            if (closed.get()) {
                op.settleCancelled()
            } else {
                op.settle(Result.failure(SecureStoreException("failed")))
            }
        }
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        val snapshot: List<PendingOperation<*>>
        synchronized(operationsMutex) {
            snapshot = pendingOperations.toList()
            pendingOperations.clear()
        }
        val handles = snapshot.mapNotNull { it.detachBiometricHandle() }
        if (handles.isNotEmpty()) {
            mainDispatcher {
                for (handle in handles) {
                    runCatching { handle.cancel() }
                }
            }
        }
        for (op in snapshot) {
            op.abandon()
            op.settleCancelled()
        }
        (readExecutor as? ExecutorService)?.shutdown()
        if (writeExecutor !== readExecutor) {
            (writeExecutor as? ExecutorService)?.shutdown()
        }
    }

    private fun <T> deliver(callback: (Result<T>) -> Unit, result: Result<T>) {
        mainDispatcher {
            val outcome = if (closed.get()) {
                (result.getOrNull() as? ByteArray)?.fill(0)
                Result.failure(SecureStoreException("cancelled"))
            } else {
                result
            }
            callback(outcome)
        }
    }
}

internal object SecureStoreDefaults {
    fun atomicMover(): (Path, Path) -> Unit = { source, target ->
        Files.move(
            source,
            target,
            StandardCopyOption.REPLACE_EXISTING,
            StandardCopyOption.ATOMIC_MOVE,
        )
    }

    fun readExecutor(): ExecutorService =
        Executors.newFixedThreadPool(2) { runnable ->
            Thread(runnable, "keeva-store-read").apply { isDaemon = true }
        }

    fun writeExecutor(): ExecutorService =
        Executors.newFixedThreadPool(2) { runnable ->
            Thread(runnable, "keeva-store-write").apply { isDaemon = true }
        }

    fun mainDispatcher(): (() -> Unit) -> Unit {
        val looper = Looper.getMainLooper() ?: return { block -> block() }
        val handler = Handler(looper)
        return { block -> handler.post(block) }
    }

    fun mapKeyAccessFailure(t: Throwable): SecureStoreException = when (t) {
        is SecureStoreException -> t
        is UserNotAuthenticatedException,
        is InvalidAlgorithmParameterException,
        is ProviderException,
        is KeyStoreException,
        is UnrecoverableEntryException,
        -> SecureStoreException("unavailable", AndroidKeyStoreBackend.keystoreSystemError(t))
        else -> mapUnexpectedFailure(t)
    }

    fun mapUnexpectedFailure(t: Throwable): SecureStoreException =
        SecureStoreException(
            code = "failed",
            systemError = AndroidKeyStoreBackend.mapUnexpectedSystemError(t),
        )
}
