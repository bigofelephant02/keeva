package tech.taicheng.keelune

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.browser.customtabs.CustomTabsClient
import androidx.browser.customtabs.CustomTabsIntent
import androidx.browser.customtabs.CustomTabsService
import java.net.URI
import java.net.URISyntaxException
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

internal interface WebAuthPort {
    fun open(authUrl: String, callbackScheme: String, callback: (Result<String>) -> Unit)
}

internal interface CustomTabsBackend {
    fun launch(authUrl: String)
    fun launch(authUrl: String, callbackScheme: String) = launch(authUrl)
}

internal class WebAuthException(val code: String) : Exception()

internal class AndroidWebAuth(
    private val backend: CustomTabsBackend,
    private val cancelPoster: (Runnable) -> Unit = defaultCancelPoster(),
) : WebAuthPort {
    private class Pending(
        val callbackScheme: String,
        val callback: (Result<String>) -> Unit,
        var hasPaused: Boolean = false,
        var cancelScheduled: Boolean = false,
        val settled: AtomicBoolean = AtomicBoolean(false),
    )

    private val lock = Any()
    private var pending: Pending? = null

    override fun open(authUrl: String, callbackScheme: String, callback: (Result<String>) -> Unit) {
        if (!isValidCustomCallbackScheme(callbackScheme) || !isHttpsUrl(authUrl)) {
            callback(Result.failure(WebAuthException("failed")))
            return
        }
        val current = Pending(callbackScheme, callback)
        val accepted = synchronized(lock) {
            if (pending != null) {
                false
            } else {
                pending = current
                true
            }
        }
        if (!accepted) {
            callback(Result.failure(WebAuthException("failed")))
            return
        }
        try {
            backend.launch(authUrl, callbackScheme)
        } catch (error: Exception) {
            val failure = if (error is WebAuthException) error else WebAuthException("failed")
            settle(current, Result.failure(failure))
        }
    }

    private fun isValidCustomCallbackScheme(scheme: String): Boolean {
        if (scheme.isEmpty()) return false
        val first = scheme[0]
        if (!isAsciiAlpha(first)) return false
        for (i in 1 until scheme.length) {
            val ch = scheme[i]
            if (!isAsciiAlpha(ch) && ch !in '0'..'9' && ch != '+' && ch != '-' && ch != '.') {
                return false
            }
        }
        return scheme.lowercase(Locale.ROOT) !in BLOCKED_CALLBACK_SCHEMES
    }

    private fun isAsciiAlpha(ch: Char): Boolean = ch in 'a'..'z' || ch in 'A'..'Z'

    private fun isHttpsUrl(raw: String): Boolean {
        if (raw.isBlank() || raw.any { it.isISOControl() || it.isWhitespace() }) return false
        val parsed = try {
            URI(raw)
        } catch (_: URISyntaxException) {
            return false
        }
        return !parsed.isOpaque && parsed.scheme.equals("https", ignoreCase = true) &&
            !parsed.host.isNullOrBlank()
    }

    fun onPause() {
        synchronized(lock) {
            pending?.hasPaused = true
        }
    }

    fun onResume() {
        val candidate = synchronized(lock) {
            val current = pending ?: return
            // onResume can run once at launch before Custom Tabs pauses the host.
            if (!current.hasPaused || current.cancelScheduled) return
            current.cancelScheduled = true
            current
        }
        cancelPoster(Runnable { settle(candidate, Result.failure(WebAuthException("cancelled"))) })
    }

    fun onNewIntent(callbackUri: String?) {
        if (callbackUri == null) return
        val colonIndex = callbackUri.indexOf(':')
        if (colonIndex <= 0) return
        val scheme = callbackUri.substring(0, colonIndex)
        val matched = synchronized(lock) {
            val current = pending ?: return@synchronized null
            if (!scheme.equals(current.callbackScheme, ignoreCase = true)) {
                return@synchronized null
            }
            current
        } ?: return
        settle(matched, Result.success(callbackUri))
    }

    fun close() {
        val current = synchronized(lock) { pending } ?: return
        settle(current, Result.failure(WebAuthException("cancelled")))
    }

    private fun settle(candidate: Pending, result: Result<String>): Boolean {
        val ownsPending = synchronized(lock) {
            if (pending === candidate) {
                pending = null
                true
            } else {
                false
            }
        }
        if (!ownsPending || !candidate.settled.compareAndSet(false, true)) {
            return false
        }
        candidate.callback(result)
        return true
    }

    companion object {
        private val BLOCKED_CALLBACK_SCHEMES = setOf(
            "http",
            "https",
            "file",
            "data",
            "javascript",
            "js",
            "about",
            "blob",
        )

        private fun defaultCancelPoster(): (Runnable) -> Unit {
            val looper = Looper.getMainLooper() ?: return { runnable -> runnable.run() }
            val handler = Handler(looper)
            return { runnable -> handler.post(runnable) }
        }
    }
}

internal interface CustomTabsSystem {
    fun handlesCallbackScheme(callbackScheme: String): Boolean = true
    fun candidatePackages(): List<String>
    fun preferredPackage(candidates: List<String>?): String?
    fun launch(authUrl: String, packageName: String)
}

internal class AndroidCustomTabsBackend(
    private val system: CustomTabsSystem,
) : CustomTabsBackend {
    constructor(activity: Activity) : this(AndroidCustomTabsSystem(activity))

    override fun launch(authUrl: String) {
        val packageName = system.preferredPackage(system.candidatePackages())
            ?: throw WebAuthException("unsupported")
        try {
            system.launch(authUrl, packageName)
        } catch (_: ActivityNotFoundException) {
            throw WebAuthException("unsupported")
        }
    }

    override fun launch(authUrl: String, callbackScheme: String) {
        if (!system.handlesCallbackScheme(callbackScheme)) {
            throw WebAuthException("failed")
        }
        launch(authUrl)
    }
}

private class AndroidCustomTabsSystem(
    private val activity: Activity,
) : CustomTabsSystem {
    override fun handlesCallbackScheme(callbackScheme: String): Boolean {
        val probe = Intent(Intent.ACTION_VIEW, Uri.parse("$callbackScheme://")).apply {
            addCategory(Intent.CATEGORY_BROWSABLE)
            setPackage(activity.packageName)
        }
        return activity.packageManager.queryIntentActivities(
            probe,
            PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()),
        ).isNotEmpty()
    }

    override fun candidatePackages(): List<String> = activity.packageManager.queryIntentServices(
        Intent(CustomTabsService.ACTION_CUSTOM_TABS_CONNECTION),
        PackageManager.ResolveInfoFlags.of(0L),
    ).map { it.serviceInfo.packageName }

    override fun preferredPackage(candidates: List<String>?): String? =
        CustomTabsClient.getPackageName(activity, candidates)

    override fun launch(authUrl: String, packageName: String) {
        val customTab = CustomTabsIntent.Builder().build()
        customTab.intent.setPackage(packageName)
        customTab.launchUrl(activity, Uri.parse(authUrl))
    }
}
