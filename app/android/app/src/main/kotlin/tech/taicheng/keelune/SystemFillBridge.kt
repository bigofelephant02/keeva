package tech.taicheng.keelune

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.view.autofill.AutofillManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

internal data class SystemFillStatusSnapshot(
    val autofillEnabled: Boolean,
) {
    fun toWireMap(): Map<String, Any> = mapOf(
        "autofillEnabled" to autofillEnabled,
    )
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
}

internal class AndroidSystemFillSettingsPort(
    private val context: Context,
    private val launcher: (Intent) -> Boolean,
) : SystemFillSettingsPort {
    override fun status(): SystemFillStatusSnapshot {
        val manager = context.getSystemService(AutofillManager::class.java)
        return SystemFillStatusSnapshot(
            autofillEnabled = manager?.hasEnabledAutofillServices() == true,
        )
    }

    override fun openSystemSettings(): Boolean {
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
                val result = try {
                    DispatchResult.Success(settingsPort.openSystemSettings())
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
            else -> respond(DispatchResult.NotImplemented)
        }
    }

    companion object {
        const val CHANNEL = "keelune/system_fill"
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
