package tech.taicheng.keelune

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.browser.customtabs.CustomTabsClient
import androidx.browser.customtabs.CustomTabsIntent
import androidx.browser.customtabs.CustomTabsService
import java.net.URI
import java.net.URISyntaxException

internal interface WebAuthPort {
    fun open(authUrl: String, callbackScheme: String, callback: (Result<String>) -> Unit)
}

internal interface CustomTabsBackend {
    fun launch(authUrl: String)
}

internal class WebAuthException(val code: String) : Exception()

internal class AndroidWebAuth(
    private val backend: CustomTabsBackend,
) : WebAuthPort {
    private class Pending(
        val callbackScheme: String,
        val callback: (Result<String>) -> Unit,
        var hasPaused: Boolean = false,
    )

    private var pending: Pending? = null

    override fun open(authUrl: String, callbackScheme: String, callback: (Result<String>) -> Unit) {
        if (pending != null || callbackScheme != "keelune" || !isHttpsUrl(authUrl)) {
            callback(Result.failure(WebAuthException("failed")))
            return
        }
        val current = Pending(callbackScheme, callback)
        pending = current
        try {
            backend.launch(authUrl)
        } catch (error: Exception) {
            if (pending !== current) return
            pending = null
            val failure = if (error is WebAuthException) error else WebAuthException("failed")
            current.callback(Result.failure(failure))
        }
    }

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
        pending?.hasPaused = true
    }

    fun onResume() {
        val current = pending ?: return
        // onResume can run once at launch before Custom Tabs pauses the host.
        if (!current.hasPaused) return
        pending = null
        current.callback(Result.failure(WebAuthException("cancelled")))
    }

    fun onNewIntent(callbackUri: String?) {
        val current = pending ?: return
        // Match only the scheme. Rust validates the unmodified callback address.
        val scheme = callbackUri?.substringBefore(':', missingDelimiterValue = "")
        if (scheme != current.callbackScheme) return
        pending = null
        current.callback(Result.success(requireNotNull(callbackUri)))
    }

    fun close() {
        val current = pending ?: return
        pending = null
        current.callback(Result.failure(WebAuthException("cancelled")))
    }
}

internal interface CustomTabsSystem {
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
}

private class AndroidCustomTabsSystem(
    private val activity: Activity,
) : CustomTabsSystem {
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
