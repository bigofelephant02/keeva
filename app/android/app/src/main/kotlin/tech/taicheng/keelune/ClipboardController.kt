package tech.taicheng.keelune

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import java.util.UUID

internal interface ClipboardPort {
    fun write(text: String, concealed: Boolean): String
    fun clearIfToken(token: String): Boolean
}

internal interface ClipboardDriver {
    fun setPrimaryClip(text: String, concealed: Boolean)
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

    override fun setPrimaryClip(text: String, concealed: Boolean) {
        val clip = ClipData.newPlainText("", text)
        if (concealed) {
            val extras = PersistableBundle().apply {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
            clip.description.extras = extras
        }
        clipboardManager.setPrimaryClip(clip)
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
    private var pendingOwnWrites = 0

    init {
        driver.setOnPrimaryClipChangedListener {
            onPrimaryClipChanged()
        }
    }

    override fun write(text: String, concealed: Boolean): String {
        val token = UUID.randomUUID().toString()
        synchronized(lock) {
            pendingOwnWrites += 1
            activeToken = token
        }
        try {
            driver.setPrimaryClip(text, concealed)
        } catch (t: Throwable) {
            synchronized(lock) {
                if (pendingOwnWrites > 0) {
                    pendingOwnWrites -= 1
                }
                if (activeToken == token) {
                    activeToken = null
                }
            }
            throw t
        }
        return token
    }

    override fun clearIfToken(token: String): Boolean {
        if (token.isEmpty()) return false
        synchronized(lock) {
            if (activeToken != token) {
                return false
            }
            activeToken = null
        }
        driver.clearPrimaryClip()
        return true
    }

    private fun onPrimaryClipChanged() {
        synchronized(lock) {
            if (pendingOwnWrites > 0) {
                pendingOwnWrites -= 1
            } else {
                activeToken = null
            }
        }
    }

    override fun close() {
        synchronized(lock) {
            activeToken = null
            pendingOwnWrites = 0
        }
        driver.removeOnPrimaryClipChangedListener()
    }
}
