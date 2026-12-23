package tech.taicheng.keeva

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import java.util.UUID

internal const val EXTRA_IS_SENSITIVE_COMPAT = "android.content.extra.IS_SENSITIVE"

internal fun sensitiveClipExtraKey(): String =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        ClipDescription.EXTRA_IS_SENSITIVE
    } else {
        EXTRA_IS_SENSITIVE_COMPAT
    }

internal enum class ClipboardClearResult {
    CLEARED,
    OWNER_CHANGED,
    FAILED,
}

internal interface ClipboardPort {
    fun write(text: String, concealed: Boolean): String
    fun clearIfToken(token: String): ClipboardClearResult
}

internal interface ClipboardDriver {
    fun setPrimaryClip(text: String, concealed: Boolean): Long?
    fun currentClipTimestamp(): Long?
    fun clearPrimaryClip()
    fun setOnPrimaryClipChangedListener(listener: () -> Unit)
    fun removeOnPrimaryClipChangedListener() {}
}

internal class AndroidClipboardDriver(
    context: Context,
) : ClipboardDriver {
    private val clipboardManager =
        context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    private var registeredListener: ClipboardManager.OnPrimaryClipChangedListener? = null

    override fun setPrimaryClip(text: String, concealed: Boolean): Long? {
        val clip = ClipData.newPlainText("", text)
        if (concealed) {
            val extras = PersistableBundle().apply {
                putBoolean(sensitiveClipExtraKey(), true)
            }
            clip.description.extras = extras
        }
        clipboardManager.setPrimaryClip(clip)
        return readTimestampSafely()
    }

    override fun currentClipTimestamp(): Long? =
        clipboardManager.primaryClipDescription?.timestamp?.takeIf { it > 0L }

    private fun readTimestampSafely(): Long? = try {
        currentClipTimestamp()
    } catch (_: RuntimeException) {
        null
    }

    override fun clearPrimaryClip() {
        clipboardManager.clearPrimaryClip()
    }

    override fun setOnPrimaryClipChangedListener(listener: () -> Unit) {
        removeOnPrimaryClipChangedListener()
        val platformListener = ClipboardManager.OnPrimaryClipChangedListener { listener() }
        registeredListener = platformListener
        clipboardManager.addPrimaryClipChangedListener(platformListener)
    }

    override fun removeOnPrimaryClipChangedListener() {
        registeredListener?.let { existing ->
            clipboardManager.removePrimaryClipChangedListener(existing)
        }
        registeredListener = null
    }
}

internal class ClipboardController(
    private val driver: ClipboardDriver,
) : ClipboardPort, AutoCloseable {
    constructor(context: Context) : this(AndroidClipboardDriver(context))

    private val lock = Any()
    private var activeToken: String? = null
    private var activeTimestamp: Long? = null
    private var writingThread: Thread? = null

    init {
        driver.setOnPrimaryClipChangedListener {
            onPrimaryClipChanged()
        }
    }

    override fun write(text: String, concealed: Boolean): String {
        val token = UUID.randomUUID().toString()
        val currentThread = Thread.currentThread()
        synchronized(lock) {
            writingThread = currentThread
            activeToken = token
            activeTimestamp = null
        }
        val writtenTimestamp = try {
            driver.setPrimaryClip(text, concealed)
        } catch (t: Throwable) {
            synchronized(lock) {
                if (writingThread === currentThread) {
                    writingThread = null
                }
                if (activeToken == token) {
                    activeToken = null
                    activeTimestamp = null
                }
            }
            throw t
        }
        val postTimestamp = try {
            driver.currentClipTimestamp()
        } catch (_: RuntimeException) {
            writtenTimestamp
        }
        synchronized(lock) {
            if (writingThread === currentThread) {
                writingThread = null
            }
            if (activeToken == token) {
                if (writtenTimestamp != null && postTimestamp != null && postTimestamp != writtenTimestamp) {
                    activeToken = null
                    activeTimestamp = null
                } else {
                    activeTimestamp = writtenTimestamp
                }
            }
        }
        return token
    }

    override fun clearIfToken(token: String): ClipboardClearResult {
        if (token.isEmpty()) return ClipboardClearResult.FAILED
        val expectedTimestamp = synchronized(lock) {
            if (activeToken != token) {
                return ClipboardClearResult.OWNER_CHANGED
            }
            activeTimestamp
        } ?: return ClipboardClearResult.FAILED

        val observedTimestamp = try {
            driver.currentClipTimestamp()
        } catch (_: RuntimeException) {
            return ClipboardClearResult.FAILED
        } ?: return ClipboardClearResult.FAILED

        if (observedTimestamp != expectedTimestamp) {
            synchronized(lock) {
                if (activeToken == token) {
                    activeToken = null
                    activeTimestamp = null
                }
            }
            return ClipboardClearResult.OWNER_CHANGED
        }

        val stillOwned = synchronized(lock) {
            if (activeToken != token) {
                false
            } else {
                activeToken = null
                activeTimestamp = null
                true
            }
        }
        if (!stillOwned) {
            return ClipboardClearResult.OWNER_CHANGED
        }

        return try {
            driver.clearPrimaryClip()
            ClipboardClearResult.CLEARED
        } catch (_: RuntimeException) {
            ClipboardClearResult.FAILED
        }
    }

    private fun onPrimaryClipChanged() {
        val currentThread = Thread.currentThread()
        if (synchronized(lock) { writingThread === currentThread }) {
            return
        }
        // Verify observed clip timestamp instead of counting own writes so coalesced
        // notifications cannot leave a stale count that swallows later external writes.
        val observedTimestamp = try {
            driver.currentClipTimestamp()
        } catch (_: RuntimeException) {
            null
        }
        synchronized(lock) {
            val expected = activeTimestamp
            if (observedTimestamp != null && expected != null && observedTimestamp != expected) {
                activeToken = null
                activeTimestamp = null
            }
        }
    }

    override fun close() {
        synchronized(lock) {
            activeToken = null
            activeTimestamp = null
            writingThread = null
        }
        driver.removeOnPrimaryClipChangedListener()
    }
}

internal class SharedClipboardHolder(
    private val factory: () -> ClipboardController,
) {
    @Volatile
    private var instance: ClipboardController? = null

    fun getOrCreate(): ClipboardController {
        instance?.let { return it }
        return synchronized(this) {
            instance ?: factory().also { instance = it }
        }
    }

    companion object {
        @Volatile
        private var processShared: ClipboardController? = null

        fun shared(context: Context): ClipboardController {
            processShared?.let { return it }
            return synchronized(this) {
                processShared ?: ClipboardController(context.applicationContext).also {
                    processShared = it
                }
            }
        }
    }
}
