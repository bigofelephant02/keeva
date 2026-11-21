package dev.keeplune.keeplune

import android.app.Activity
import io.flutter.plugin.common.MethodChannel

/** Narrow OS adapter. Never stores vault state, field history or copied text. */
class ContentActions(private val activity: Activity, private val channel: MethodChannel) {
    private external fun consumeWebsite(host: Long, handle: Long, epoch: Long, ticket: Long): Int
    private var bridgeLoaded = false
    // Called synchronously by the Rust one-use ticket consumer on the UI thread.
    fun openWebsite(value: String): Boolean = try {
        val uri = android.net.Uri.parse(value.trim())
        if (!activity.hasWindowFocus() || uri.scheme?.lowercase() !in listOf("https", "http") || uri.host.isNullOrBlank() || uri.userInfo != null) false
        else { activity.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, uri).addCategory(android.content.Intent.CATEGORY_BROWSABLE)); true }
    } catch (_: Exception) { false }
    private val preferences = activity.getSharedPreferences("app-preferences", Activity.MODE_PRIVATE)
    fun close() = channel.setMethodCallHandler(null)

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
                "entryMetadataDirectory" -> try {
                    val directory = java.io.File(activity.filesDir, "entry-metadata")
                    check(directory.isDirectory || directory.mkdir())
                    result.success(directory.absolutePath)
                } catch (_: Exception) { result.error("metadata_unavailable", null, null) }
                "vaultMetadataDirectory" -> try {
                    val directory = java.io.File(activity.filesDir, "vault-metadata")
                    check(directory.isDirectory || directory.mkdir())
                    result.success(directory.absolutePath)
                } catch (_: Exception) { result.error("metadata_unavailable", null, null) }
                "readPreferences" -> try {
                    result.success(preferences.getString("value", null))
                } catch (_: Exception) { result.error("preferences", "无法读取设置。", null) }
                // TODO: Bind a clipboard with native write-time revocation.
                else -> result.notImplemented()
            }
        }
    }
}
