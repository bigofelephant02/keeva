package tech.taicheng.keeva

import android.app.Activity
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.view.autofill.AutofillManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

internal sealed interface DispatchResult {
    data class Success(val value: Any?) : DispatchResult
    data class Error(
        val code: String,
        val message: String? = null,
        val details: Any? = null,
    ) : DispatchResult
    data object NotImplemented : DispatchResult
}

internal enum class ChromeThirdPartyAutofillState(val wire: String) {
    ENABLED("enabled"),
    DISABLED("disabled"),
    UNKNOWN("unknown"),
}

internal data class SystemFillStatusSnapshot(
    val autofillEnabled: Boolean,
    val chromeThirdPartyAutofill: ChromeThirdPartyAutofillState = ChromeThirdPartyAutofillState.UNKNOWN,
    val chromePackage: String? = null,
) {
    fun toWireMap(): Map<String, Any?> = buildMap {
        put("autofillEnabled", autofillEnabled)
        if (chromeThirdPartyAutofill != ChromeThirdPartyAutofillState.UNKNOWN) {
            put("chromeThirdPartyAutofill", chromeThirdPartyAutofill.wire)
        }
        if (!chromePackage.isNullOrEmpty()) {
            put("chromePackage", chromePackage)
        }
    }
}

/** Structured result of `completeFill` sent to Flutter. Never carries credentials. */
internal object SystemFillOutcome {
    fun done(): Map<String, Any?> = mapOf("status" to "done")

    fun fromConfirm(response: SystemFillConfirmResponse): Map<String, Any?> = when (response) {
        is SystemFillConfirmResponse.Confirmed -> done()
        is SystemFillConfirmResponse.NeedsConfirmation -> mapOf(
            "status" to "needsConfirmation",
            "targetLabel" to response.targetLabel,
            "entryTitle" to response.entryTitle,
        )
        SystemFillConfirmResponse.Locked -> mapOf("status" to "locked")
        SystemFillConfirmResponse.InvalidToken -> mapOf("status" to "invalidToken")
        SystemFillConfirmResponse.Expired -> mapOf("status" to "expired")
        SystemFillConfirmResponse.Unavailable -> mapOf("status" to "unavailable")
    }

    fun fromRelease(response: SystemFillReleaseResponse): Map<String, Any?> = when (response) {
        is SystemFillReleaseResponse.Released -> done()
        is SystemFillReleaseResponse.NeedsConfirmation -> mapOf(
            "status" to "needsConfirmation",
            "targetLabel" to response.targetLabel,
            "entryTitle" to response.entryTitle,
        )
        SystemFillReleaseResponse.Locked -> mapOf("status" to "locked")
        SystemFillReleaseResponse.InvalidToken -> mapOf("status" to "invalidToken")
        SystemFillReleaseResponse.Expired -> mapOf("status" to "expired")
        SystemFillReleaseResponse.Unavailable -> mapOf("status" to "unavailable")
    }

    /**
     * Releases [entryToken] through [backend] and, on success, lets [onReleased] consume
     * the credentials. Only calls [SystemAutofillBackend.confirm] after explicit [confirmed].
     */
    fun confirmAndRelease(
        backend: SystemAutofillBackend,
        entryToken: String,
        confirmed: Boolean,
        nowMs: Long,
        onReleased: (SystemFillReleaseResponse.Released) -> Boolean,
    ): Map<String, Any?> {
        val confirmationToken = if (confirmed) {
            when (val confirm = backend.confirm(entryToken, nowMs)) {
                is SystemFillConfirmResponse.Confirmed -> confirm.confirmationToken
                else -> return fromConfirm(confirm)
            }
        } else {
            null
        }
        val response = backend.release(entryToken, confirmationToken, nowMs)
        if (response is SystemFillReleaseResponse.Released && !onReleased(response)) {
            return fromRelease(SystemFillReleaseResponse.Unavailable)
        }
        return fromRelease(response)
    }

    /**
     * Completes a `MODE_CREDENTIAL_AUTH` pick. Calls [SystemAutofillBackend.confirm] only when
     * [confirmed] is true (`requiresConfirmation`), passing either the minted `confirmationToken`
     * or `null` (when unconfirmed) to [onConfirmed]. Returns `"done"` only when OS result
     * construction succeeds.
     */
    fun completeCredentialAuth(
        backend: SystemAutofillBackend,
        entryToken: String,
        confirmed: Boolean,
        nowMs: Long,
        onConfirmed: (String?) -> Boolean,
    ): Map<String, Any?> {
        val confirmationToken = if (confirmed) {
            when (val confirm = backend.confirm(entryToken, nowMs)) {
                is SystemFillConfirmResponse.Confirmed -> confirm.confirmationToken
                else -> return fromConfirm(confirm)
            }
        } else {
            null
        }
        return if (onConfirmed(confirmationToken)) {
            done()
        } else {
            fromConfirm(SystemFillConfirmResponse.Unavailable)
        }
    }
}

internal interface SystemFillSettingsPort {
    fun status(): SystemFillStatusSnapshot
    fun openSystemSettings(): Boolean
    fun openSystemSettings(target: String?, packageName: String?): Boolean = openSystemSettings()
}

internal interface SystemFillSessionPort {
    fun pendingRequest(): Map<String, Any?>?

    /**
     * Completes the fill. Dart sends only the entry token and the confirmation flag;
     * the host resolves credentials through JNI off the main thread and returns a
     * wire outcome map (see [SystemFillOutcome]) or null when rejected.
     */
    fun completeFill(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit)
    fun cancelFill()
    fun completePasskeyAssert(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) =
        callback(null)
    fun completePasskeyCreate(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) =
        callback(null)
    fun failPasskeyRequest(args: Map<*, *>?) = cancelFill()
}

internal class AndroidSystemFillSettingsPort(
    private val context: Context,
    private val launcher: (Intent) -> Boolean,
    private val chromeThirdPartyReader: (String) -> Int? = { pkg ->
        queryChromeThirdPartyState(context.contentResolver, pkg)
    },
) : SystemFillSettingsPort {
    override fun status(): SystemFillStatusSnapshot {
        val manager = context.getSystemService(AutofillManager::class.java)
        val (chromeState, chromePkg) = detectChromeThirdPartyState(chromeThirdPartyReader)
        return SystemFillStatusSnapshot(
            autofillEnabled = manager?.hasEnabledAutofillServices() == true,
            chromeThirdPartyAutofill = chromeState,
            chromePackage = chromePkg,
        )
    }

    override fun openSystemSettings(): Boolean = openSystemSettings(target = null, packageName = null)

    override fun openSystemSettings(target: String?, packageName: String?): Boolean {
        if (target == TARGET_CHROME) {
            return openChromeAutofillSettings(packageName)
        }
        val specific = Intent(Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE).apply {
            data = Uri.parse("package:${context.packageName}")
            if (context !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (launcher(specific)) {
            return true
        }
        val fallback = Intent(Settings.ACTION_SETTINGS).apply {
            if (context !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return launcher(fallback)
    }

    private fun openChromeAutofillSettings(requestedPackage: String?): Boolean {
        val candidates = buildList {
            if (!requestedPackage.isNullOrBlank() && requestedPackage in CHROME_PACKAGES) {
                add(requestedPackage)
            }
            for (pkg in CHROME_PACKAGES) {
                if (pkg !in this) add(pkg)
            }
        }
        for (pkg in candidates) {
            val intent = Intent(Intent.ACTION_APPLICATION_PREFERENCES).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addCategory(Intent.CATEGORY_APP_BROWSER)
                addCategory(Intent.CATEGORY_PREFERENCE)
                setPackage(pkg)
                if (context !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (launcher(intent)) {
                return true
            }
        }
        return false
    }

    companion object {
        const val TARGET_CHROME = "chrome"
        private const val CHROME_PROVIDER_SUFFIX = ".AutofillThirdPartyModeContentProvider"
        private const val CHROME_PROVIDER_PATH = "autofill_third_party_mode"
        private const val CHROME_STATE_COLUMN = "autofill_third_party_state"
        val CHROME_PACKAGES = listOf(
            "com.android.chrome",
            "com.chrome.beta",
            "com.chrome.dev",
            "com.chrome.canary",
        )

        internal fun detectChromeThirdPartyState(
            reader: (String) -> Int?,
        ): Pair<ChromeThirdPartyAutofillState, String?> {
            var enabledPackage: String? = null
            for (pkg in CHROME_PACKAGES) {
                when (reader(pkg)) {
                    0 -> return ChromeThirdPartyAutofillState.DISABLED to pkg
                    1 -> if (enabledPackage == null) enabledPackage = pkg
                }
            }
            return if (enabledPackage != null) {
                ChromeThirdPartyAutofillState.ENABLED to enabledPackage
            } else {
                ChromeThirdPartyAutofillState.UNKNOWN to null
            }
        }

        internal fun queryChromeThirdPartyState(
            resolver: ContentResolver?,
            packageName: String,
        ): Int? {
            if (resolver == null) return null
            val uri = Uri.Builder()
                .scheme(ContentResolver.SCHEME_CONTENT)
                .authority(packageName + CHROME_PROVIDER_SUFFIX)
                .path(CHROME_PROVIDER_PATH)
                .build()
            return try {
                resolver.query(uri, arrayOf(CHROME_STATE_COLUMN), null, null, null)?.use { cursor ->
                    if (!cursor.moveToFirst()) return null
                    val index = cursor.getColumnIndex(CHROME_STATE_COLUMN)
                    if (index < 0) null else cursor.getInt(index)
                }
            } catch (_: SecurityException) {
                null
            } catch (_: IllegalArgumentException) {
                null
            } catch (_: RuntimeException) {
                null
            }
        }
    }
}

internal class SystemFillBridgeHandler(
    private val settingsPort: SystemFillSettingsPort,
    private val sessionPort: SystemFillSessionPort? = null,
    private val mainPoster: (Runnable) -> Unit = defaultMainDispatcher(),
) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val replied = AtomicBoolean(false)
        dispatchAsync(call.method, call.arguments) { response ->
            mainPoster {
                if (!replied.compareAndSet(false, true)) return@mainPoster
                when (response) {
                    is DispatchResult.Success -> result.success(response.value)
                    is DispatchResult.Error -> result.error(response.code, response.message, response.details)
                    DispatchResult.NotImplemented -> result.notImplemented()
                }
            }
        }
    }

    internal fun dispatch(method: String, arguments: Any?): DispatchResult {
        var captured: DispatchResult? = null
        dispatchAsync(method, arguments) { captured = it }
        return requireNotNull(captured) { "Async dispatch did not settle synchronously for $method" }
    }

    internal fun dispatchAsync(
        method: String,
        arguments: Any?,
        respond: (DispatchResult) -> Unit,
    ) {
        val args = arguments as? Map<*, *>
        when (method) {
            "getSystemFillStatus" -> {
                val result = try {
                    DispatchResult.Success(settingsPort.status().toWireMap())
                } catch (_: RuntimeException) {
                    DispatchResult.Error("unavailable")
                }
                respond(result)
            }
            "openSystemFillSettings" -> {
                val target = args?.get("target") as? String
                val packageName = args?.get("packageName") as? String
                val result = try {
                    DispatchResult.Success(settingsPort.openSystemSettings(target, packageName))
                } catch (_: RuntimeException) {
                    DispatchResult.Success(false)
                }
                respond(result)
            }
            "getPendingFillRequest" -> {
                val session = sessionPort
                respond(DispatchResult.Success(session?.pendingRequest()))
            }
            "completeFill" -> {
                val session = sessionPort ?: run {
                    respond(DispatchResult.Error("unavailable"))
                    return
                }
                try {
                    session.completeFill(args) { outcome ->
                        if (outcome != null) {
                            respond(DispatchResult.Success(outcome))
                        } else {
                            respond(DispatchResult.Error("failed"))
                        }
                    }
                } catch (_: RuntimeException) {
                    respond(DispatchResult.Error("failed"))
                }
            }
            "cancelFill" -> {
                val session = sessionPort ?: run {
                    respond(DispatchResult.Error("unavailable"))
                    return
                }
                session.cancelFill()
                respond(DispatchResult.Success(null))
            }
            "completePasskeyAssert" -> {
                val session = sessionPort ?: run {
                    respond(DispatchResult.Error("unavailable"))
                    return
                }
                try {
                    session.completePasskeyAssert(args) { outcome ->
                        if (outcome != null) {
                            respond(DispatchResult.Success(outcome))
                        } else {
                            respond(DispatchResult.Error("failed"))
                        }
                    }
                } catch (_: RuntimeException) {
                    respond(DispatchResult.Error("failed"))
                }
            }
            "completePasskeyCreate" -> {
                val session = sessionPort ?: run {
                    respond(DispatchResult.Error("unavailable"))
                    return
                }
                try {
                    session.completePasskeyCreate(args) { outcome ->
                        if (outcome != null) {
                            respond(DispatchResult.Success(outcome))
                        } else {
                            respond(DispatchResult.Error("failed"))
                        }
                    }
                } catch (_: RuntimeException) {
                    respond(DispatchResult.Error("failed"))
                }
            }
            "failPasskeyRequest" -> {
                val session = sessionPort ?: run {
                    respond(DispatchResult.Error("unavailable"))
                    return
                }
                session.failPasskeyRequest(args)
                respond(DispatchResult.Success(null))
            }
            else -> respond(DispatchResult.NotImplemented)
        }
    }

    companion object {
        const val CHANNEL = "keeva/system_fill"
        const val METHOD_PENDING_FILL_REQUEST_CHANGED = "pendingFillRequestChanged"

        fun forActivity(
            activity: Activity,
            sessionPort: SystemFillSessionPort? = null,
        ): SystemFillBridgeHandler {
            val settingsPort = AndroidSystemFillSettingsPort(
                context = activity,
                launcher = { intent ->
                    if (intent.resolveActivity(activity.packageManager) == null) {
                        false
                    } else {
                        try {
                            activity.startActivity(intent)
                            true
                        } catch (_: RuntimeException) {
                            false
                        }
                    }
                },
            )
            return SystemFillBridgeHandler(
                settingsPort = settingsPort,
                sessionPort = sessionPort,
            )
        }
    }
}
