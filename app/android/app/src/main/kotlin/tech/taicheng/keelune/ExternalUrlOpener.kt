package tech.taicheng.keelune

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import java.net.URI
import java.net.URISyntaxException

internal interface ExternalUrlPort {
    fun open(url: String): Boolean
}

internal fun isAllowedExternalUrl(raw: String): Boolean {
    if (raw.isBlank()) return false
    if (raw.any { it.isISOControl() || it.isWhitespace() }) return false
    val parsed = try {
        URI(raw)
    } catch (_: URISyntaxException) {
        return false
    }
    if (parsed.isOpaque) return false
    val scheme = parsed.scheme?.lowercase() ?: return false
    if (scheme != "http" && scheme != "https") return false
    return !parsed.host.isNullOrBlank()
}

internal class AndroidExternalUrlOpener(
    private val context: Context,
) : ExternalUrlPort {
    override fun open(url: String): Boolean {
        if (!isAllowedExternalUrl(url)) return false
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}
