package dev.keeplune.keeplune

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** Narrow OS adapter. Never stores vault state, field history or copied text. */
class ContentActions(private val activity: Activity, channel: MethodChannel) {
    private external fun consumeWebsite(host: Long, handle: Long, epoch: Long, ticket: Long): Int
    private var bridgeLoaded = false
    // Called synchronously by the Rust one-use ticket consumer on the UI thread.
    fun openWebsite(value: String): Boolean = try {
        val uri = android.net.Uri.parse(value.trim())
        if (!activity.hasWindowFocus() || uri.scheme?.lowercase() !in listOf("https", "http") || uri.host.isNullOrBlank() || uri.userInfo != null) false
        else { activity.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, uri).addCategory(android.content.Intent.CATEGORY_BROWSABLE)); true }
    } catch (_: Exception) { false }
    private val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    private val handler = Handler(Looper.getMainLooper())
    private var owned: String? = null
    private var expires = 0L
    private var cleared = false
    private val preferences = activity.getSharedPreferences("app-preferences", Activity.MODE_PRIVATE)
    private val ownerKey = "dev.keeplune.clipboard.owner"
    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "openPreparedWebsite" -> try {
                    val host = call.argument<Number>("host")?.toLong() ?: throw IllegalArgumentException()
                    val handle = call.argument<Number>("handle")?.toLong() ?: throw IllegalArgumentException()
                    val epoch = call.argument<Number>("epoch")?.toLong() ?: throw IllegalArgumentException()
                    val ticket = call.argument<Number>("ticket")?.toLong() ?: throw IllegalArgumentException()
                    require(activity.hasWindowFocus())
                    if (!bridgeLoaded) { System.loadLibrary("keeplune_android_bridge"); bridgeLoaded = true }
                    val status = consumeWebsite(host, handle, epoch, ticket)
                    when (status) {
                        -1 -> result.notImplemented()
                        2, 3, 4, 10, 11 -> result.error("website_stale", null, null)
                        else -> result.success(status == 0)
                    }
                } catch (_: LinkageError) { result.notImplemented() }
                catch (_: Exception) { result.error("website", "无法打开网址，请重试。", null) }
                "entryMetadataDirectory" -> result.success(
                    java.io.File(activity.filesDir, "entry-metadata").absolutePath
                )
                "vaultMetadataDirectory" -> try {
                    val directory = java.io.File(activity.filesDir, "vault-metadata")
                    check(directory.isDirectory || directory.mkdir())
                    result.success(directory.absolutePath)
                } catch (_: Exception) { result.error("metadata_unavailable", null, null) }
                "readPreferences" -> try {
                    result.success(preferences.getString("value", null))
                } catch (_: Exception) { result.error("preferences", "无法读取设置。", null) }
                "writePreferences" -> try {
                    val encoded = call.arguments as? String ?: throw IllegalArgumentException()
                    require(encoded.length <= 4096)
                    check(preferences.edit().putString("value", encoded).commit())
                    clearOwned()
                    result.success(encoded)
                } catch (_: Exception) { result.error("preferences", "无法保存设置，请重试。", null) }
                "clearSensitiveClipboard" -> {
                    result.success(clearOwned())
                }
                "clipboardNoticeSeconds" -> {
                    val nonce = owned
                    val remaining = expires - android.os.SystemClock.elapsedRealtime()
                    val seconds = try {
                        if (nonce == null) { if (cleared) 0L else null }
                        else if (remaining <= 0 || !activity.hasWindowFocus() ||
                            clipboard.primaryClipDescription?.extras?.getString(ownerKey) != nonce) null
                        else (remaining + 999) / 1000
                    } catch (_: Exception) { null }
                    result.success(seconds)
                }
                "copySensitiveText" -> try {
                    val text = call.argument<String>("text") ?: throw IllegalArgumentException()
                    val seconds = call.argument<Int>("seconds") ?: throw IllegalArgumentException()
                    require(text.toByteArray(Charsets.UTF_8).size <= 8192 && seconds in 1..300)
                    require(activity.hasWindowFocus())
                    val nonce = UUID.randomUUID().toString()
                    val clip = ClipData.newPlainText("Keelune", text)
                    clip.description.extras = PersistableBundle().apply {
                        putBoolean("android.content.extra.IS_SENSITIVE", true)
                        putString(ownerKey, nonce)
                    }
                    val rawStart = call.argument<Any>("notBeforeUnixSeconds")
                    val rawEnd = call.argument<Any>("notAfterUnixSeconds")
                    require(rawStart == null || rawStart is Int || rawStart is Long)
                    require(rawEnd == null || rawEnd is Int || rawEnd is Long)
                    val start = (rawStart as? Number)?.toLong()
                    val end = (rawEnd as? Number)?.toLong()
                    val now = System.currentTimeMillis()
                    var remaining = seconds * 1000L
                    if (start != null || end != null) {
                        val unixSeconds = now / 1000L
                        require(start != null && end != null && start in 0..unixSeconds &&
                            end > unixSeconds && end - start <= 300L)
                        remaining = minOf(remaining, end * 1000L - now)
                    }
                    val deadline = android.os.SystemClock.elapsedRealtime() + remaining
                    clipboard.setPrimaryClip(clip)
                    cleared = false
                    owned = nonce
                    expires = deadline
                    handler.postDelayed(
                        { clearExpired() },
                        maxOf(0L, deadline - android.os.SystemClock.elapsedRealtime())
                    )
                    result.success(true)
                } catch (_: Exception) { result.error("clipboard", "未能复制，请重试。", null) }
                else -> result.notImplemented()
            }
        }
    }
    private fun clearOwned(): Boolean {
        cleared = false
        if (owned == null) return true
        expires = 0L
        return clearExpired(report = false)
    }

    // Background restrictions can prevent observation; retry on resume. Never
    // clear a clip that was replaced by another app or a newer copy gesture.
    fun clearExpired(report: Boolean = true): Boolean {
        val nonce = owned ?: return true
        if (android.os.SystemClock.elapsedRealtime() < expires) return false
        return try {
            if (!activity.hasWindowFocus()) return false
            val description = clipboard.primaryClipDescription
            if (description?.extras?.getString(ownerKey) != nonce) {
                if (description == null && clipboard.hasPrimaryClip()) return false
                owned = null
                return true
            }
            if (Build.VERSION.SDK_INT >= 28) clipboard.clearPrimaryClip()
            else clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
            owned = null
            cleared = report
            true
        } catch (_: Exception) {
            false
        }
    }
}
