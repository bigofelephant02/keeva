package tech.taicheng.keelune

import android.system.ErrnoException
import android.system.OsConstants
import java.io.FileNotFoundException
import java.io.InputStream
import java.util.Collections
import java.util.IdentityHashMap
import java.util.concurrent.Executor

internal class KeyedSerialExecutor(
    private val delegate: Executor,
) {
    private val mutex = Any()
    private val queues = HashMap<String, ArrayDeque<Runnable>>()
    private val active = HashSet<String>()

    fun execute(key: String, task: Runnable) {
        val startNow: Boolean
        synchronized(mutex) {
            val queue = queues.getOrPut(key) { ArrayDeque() }
            queue.addLast(task)
            startNow = active.add(key)
        }
        if (startNow) {
            dispatchNext(key)
        }
    }

    private fun dispatchNext(key: String) {
        val next: Runnable = synchronized(mutex) {
            val queue = queues[key]
            val head = queue?.removeFirstOrNull()
            if (head == null) {
                queues.remove(key)
                active.remove(key)
                return
            }
            head
        }
        try {
            delegate.execute {
                try {
                    next.run()
                } finally {
                    dispatchNext(key)
                }
            }
        } catch (t: Throwable) {
            val hasPending = synchronized(mutex) {
                val remaining = queues[key]
                val nonEmpty = remaining != null && remaining.isNotEmpty()
                if (!nonEmpty) {
                    queues.remove(key)
                    active.remove(key)
                }
                nonEmpty
            }
            if (hasPending) {
                runCatching { dispatchNext(key) }
            }
            throw t
        }
    }
}

internal class SerializingExecutor(
    delegate: Executor,
) : Executor {
    private val keyed = KeyedSerialExecutor(delegate)

    override fun execute(command: Runnable) {
        keyed.execute(SINGLE_LANE, command)
    }

    private companion object {
        private const val SINGLE_LANE = ""
    }
}

internal object BoundedFileReader {
    private const val CHUNK_SIZE = 64 * 1024

    /**
     * Reads at most [maxBytes] into one buffer. [sizeHint] (provider-reported size, untrusted)
     * rejects oversize documents before any read and pre-sizes the buffer; the stream is
     * still bounded by [maxBytes] if the hint is wrong.
     */
    fun read(input: InputStream, maxBytes: Long, sizeHint: Long? = null): ByteArray {
        if (maxBytes < 0L) {
            throw FileOpException("io")
        }
        if (sizeHint != null && sizeHint > maxBytes) {
            throw FileOpException("tooLarge")
        }
        if (maxBytes == 0L) {
            if (input.read() >= 0) {
                throw FileOpException("tooLarge")
            }
            return ByteArray(0)
        }
        val maxCap = minOf(maxBytes, Int.MAX_VALUE.toLong()).toInt()
        if (sizeHint == 0L) {
            val first = input.read()
            if (first < 0) {
                return ByteArray(0)
            }
            val initial = ByteArray(minOf(CHUNK_SIZE, maxCap)).apply { this[0] = first.toByte() }
            return readLoop(input, initial, 1, maxCap, maxBytes)
        }
        val initialSize = when {
            sizeHint != null && sizeHint > 0L -> minOf(sizeHint, maxCap.toLong()).toInt()
            else -> minOf(CHUNK_SIZE, maxCap)
        }
        return readLoop(input, ByteArray(initialSize), 0, maxCap, maxBytes)
    }

    private fun readLoop(
        input: InputStream,
        initialBuffer: ByteArray,
        initialTotal: Int,
        maxCap: Int,
        maxBytes: Long,
    ): ByteArray {
        var buffer = initialBuffer
        var total = initialTotal
        try {
            while (true) {
                while (total < buffer.size) {
                    val count = input.read(buffer, total, buffer.size - total)
                    if (count < 0) {
                        return finishBuffer(buffer, total)
                    }
                    if (count > 0) {
                        total += count
                    }
                }
                val nextByte = input.read()
                if (nextByte < 0) {
                    return finishBuffer(buffer, total)
                }
                if (total.toLong() >= maxBytes || total == maxCap) {
                    throw FileOpException("tooLarge")
                }
                val nextCapacity = minOf(
                    maxOf(buffer.size.toLong() * 2L, total.toLong() + 1L),
                    maxCap.toLong(),
                ).toInt()
                val grown = ByteArray(nextCapacity)
                System.arraycopy(buffer, 0, grown, 0, total)
                buffer.fill(0)
                buffer = grown
                buffer[total++] = nextByte.toByte()
            }
        } catch (error: Throwable) {
            buffer.fill(0)
            throw error
        }
    }

    private fun finishBuffer(buffer: ByteArray, total: Int): ByteArray =
        if (total == buffer.size) buffer else buffer.copyOf(total).also { buffer.fill(0) }
}

internal fun findErrnoInChain(error: Throwable?): Int? {
    val visited = Collections.newSetFromMap(IdentityHashMap<Throwable, Boolean>())
    var current = error
    var depth = 0
    while (current != null && depth < 32 && visited.add(current)) {
        if (current is ErrnoException) {
            return current.errno
        }
        current = current.cause
        depth += 1
    }
    return null
}

internal fun mapPosixDetail(
    error: Throwable,
    errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
): Map<String, Any>? {
    val errno = errnoLookup(error) ?: return null
    return mapOf(
        "domain" to "posix",
        "code" to errno,
    )
}

internal fun mapFileOpError(
    error: Throwable,
    writeStarted: Boolean = false,
    errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
): FileOpException {
    val detail = mapPosixDetail(error, errnoLookup)
    if (writeStarted) {
        val preservedDetail = (error as? FileOpException)?.systemError ?: detail
        return FileOpException("outcomeUncertain", preservedDetail)
    }
    if (error is FileOpException) {
        return error
    }
    val errno = errnoLookup(error)
    if (errno != null) {
        val kind = when (errno) {
            OsConstants.ENOENT, OsConstants.ENOTDIR -> "notFound"
            OsConstants.EACCES, OsConstants.EPERM, OsConstants.EROFS -> "permissionDenied"
            OsConstants.EEXIST -> "alreadyExists"
            OsConstants.EFBIG, OsConstants.EMSGSIZE -> "tooLarge"
            OsConstants.ELOOP -> "invalidReference"
            OsConstants.ENOTSUP, OsConstants.ENOSYS, OsConstants.EXDEV -> "unsupported"
            else -> "io"
        }
        return FileOpException(kind, detail)
    }
    val kind = when (error) {
        is FileNotFoundException -> "notFound"
        is SecurityException -> "permissionDenied"
        is IllegalArgumentException -> "invalidReference"
        is UnsupportedOperationException -> "unsupported"
        else -> "io"
    }
    return FileOpException(kind, detail)
}

internal object SafWriteStateMachine {
    fun <T> executeNewWrite(
        bytes: ByteArray,
        verifyZeroSize: () -> Unit,
        openTarget: () -> T,
        writeAndSync: (T, ByteArray) -> Unit,
        finalizeTarget: (T) -> Map<String, Any?>,
        closeTarget: (T) -> Unit,
        errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
    ): Map<String, Any?> {
        var writeStarted = false
        try {
            verifyZeroSize()
            val handle = openTarget()
            var closed = false
            try {
                writeStarted = true
                writeAndSync(handle, bytes)
                closeTarget(handle)
                closed = true
                return finalizeTarget(handle)
            } finally {
                if (!closed) {
                    runCatching { closeTarget(handle) }
                }
            }
        } catch (error: Throwable) {
            throw mapFileOpError(error, writeStarted = writeStarted, errnoLookup = errnoLookup)
        } finally {
            bytes.fill(0)
        }
    }

    fun <T> executeReplace(
        bytes: ByteArray,
        openTarget: () -> T,
        writeAndSync: (T, ByteArray) -> FileIdentityValue?,
        closeTarget: (T) -> Unit,
        errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
    ): Map<String, Any>? {
        var writeStarted = false
        try {
            val handle = openTarget()
            var closed = false
            try {
                writeStarted = true
                val identity = writeAndSync(handle, bytes)
                closeTarget(handle)
                closed = true
                return identity?.toMap()
            } finally {
                if (!closed) {
                    runCatching { closeTarget(handle) }
                }
            }
        } catch (error: Throwable) {
            throw mapFileOpError(error, writeStarted = writeStarted, errnoLookup = errnoLookup)
        } finally {
            bytes.fill(0)
        }
    }
}
