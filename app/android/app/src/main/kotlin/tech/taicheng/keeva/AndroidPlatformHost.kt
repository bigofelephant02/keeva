package tech.taicheng.keeva

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.res.Configuration
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.fragment.app.FragmentActivity
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal data class WireSystemError(
    val domain: String,
    val code: Int,
)

/**
 * Process-scoped platform host backing Rust's `HostRuntime` over JNI (`android_platform_jni.rs`).
 * Owns long-lived OS primitives (SAF, Keystore/Biometric, Clipboard, URL, WebAuth, Image capture,
 * and SystemEventMonitor) so background lifecycle and security timers survive Activity recreation
 * and destruction.
 */
class AndroidPlatformHost internal constructor(
    private val supportDirectoryProvider: () -> String,
    private val filePort: FilePort,
    private val secureStorePort: SecureStorePort,
    private val clipboardPort: ClipboardPort,
    private val externalUrlPort: ExternalUrlPort,
    private val imageCapturePort: ImageCapturePort,
    private val webAuthProvider: () -> WebAuthPort?,
    private val hasActiveActivity: () -> Boolean,
    private val hasMediaActivity: () -> Boolean,
    private val mainPoster: (Runnable) -> Unit,
    private val opCompleter: (opId: Long, status: Int, payload: ByteArray?, sysDomain: String?, sysCode: Int) -> Unit,
    private val eventReporter: (eventCode: Int) -> Unit,
    private val wakeReporter: () -> Unit,
    private val onClose: () -> Unit = {},
) {
    private val closed = AtomicBoolean(false)

    // Assigned during `install` after the object is constructed.
    internal var systemEventMonitor: SystemEventMonitor? = null
    private var lifecycleCallbacks: Application.ActivityLifecycleCallbacks? = null
    private var appRef: WeakReference<Application>? = null

    private val activityLock = Any()
    private var activeActivityRef: WeakReference<FragmentActivity>? = null
    private val attachedActivities = ArrayList<ActivityEntry>()

    private class ActivityEntry(
        val activityRef: WeakReference<FragmentActivity>,
        val results: ActivityResultBridge,
        val hasMedia: Boolean,
        val webAuth: AndroidWebAuth?,
    )

    internal fun registerLifecycle(application: Application) {
        appRef = WeakReference(application)
        val callbacks = object : Application.ActivityLifecycleCallbacks {
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
                if (activity is FragmentActivity) {
                    setActiveActivity(activity)
                }
            }

            override fun onActivityStarted(activity: Activity) {
                if (activity is FragmentActivity) {
                    setActiveActivity(activity)
                }
            }

            override fun onActivityResumed(activity: Activity) {
                if (activity is FragmentActivity) {
                    setActiveActivity(activity)
                }
            }

            override fun onActivityPaused(activity: Activity) = Unit

            override fun onActivityStopped(activity: Activity) {
                if (activity is FragmentActivity) {
                    clearActiveActivityIfMatches(activity)
                }
            }

            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit

            override fun onActivityDestroyed(activity: Activity) {
                if (activity is FragmentActivity) {
                    clearActiveActivityIfMatches(activity)
                }
            }
        }
        lifecycleCallbacks = callbacks
        application.registerActivityLifecycleCallbacks(callbacks)
    }

    private fun setActiveActivity(activity: FragmentActivity) {
        synchronized(activityLock) {
            activeActivityRef = WeakReference(activity)
            val idx = attachedActivities.indexOfFirst { it.activityRef.get() === activity }
            if (idx >= 0 && idx != attachedActivities.lastIndex) {
                val entry = attachedActivities.removeAt(idx)
                attachedActivities.add(entry)
            }
        }
    }

    private fun clearActiveActivityIfMatches(activity: FragmentActivity) {
        synchronized(activityLock) {
            if (activeActivityRef?.get() === activity) {
                activeActivityRef = null
            }
        }
    }

    internal fun attachActivity(
        activity: FragmentActivity,
        results: ActivityResultBridge,
        hasMedia: Boolean,
    ) {
        val webAuth = if (hasMedia) AndroidWebAuth(AndroidCustomTabsBackend(activity)) else null
        synchronized(activityLock) {
            attachedActivities.removeAll {
                val existing = it.activityRef.get()
                existing == null || existing === activity
            }
            attachedActivities.add(
                ActivityEntry(
                    activityRef = WeakReference(activity),
                    results = results,
                    hasMedia = hasMedia,
                    webAuth = webAuth,
                ),
            )
            activeActivityRef = WeakReference(activity)
        }
    }

    internal fun detachActivity(activity: FragmentActivity) {
        val removed: ActivityEntry?
        synchronized(activityLock) {
            val idx = attachedActivities.indexOfFirst { it.activityRef.get() === activity }
            removed = if (idx >= 0) attachedActivities.removeAt(idx) else null
            attachedActivities.removeAll { it.activityRef.get() == null }
            if (activeActivityRef?.get() === activity) {
                activeActivityRef = attachedActivities.lastOrNull()?.activityRef
            }
        }
        if (removed != null) {
            removed.webAuth?.close()
            removed.results.cancelPending()
            if (removed.hasMedia) {
                CameraCaptureResultStore.clearAll()
            }
        }
    }

    internal fun currentActivity(): FragmentActivity? = synchronized(activityLock) {
        val active = activeActivityRef?.get()?.takeUnless { it.isFinishing || it.isDestroyed }
        if (active != null) return@synchronized active
        attachedActivities.asReversed()
            .firstNotNullOfOrNull { it.activityRef.get()?.takeUnless { act -> act.isFinishing || act.isDestroyed } }
    }

    private fun currentResultBridge(requireMedia: Boolean): ActivityResultBridge? = synchronized(activityLock) {
        attachedActivities.asReversed().firstOrNull { entry ->
            val act = entry.activityRef.get()
            act != null && !act.isFinishing && !act.isDestroyed && (!requireMedia || entry.hasMedia)
        }?.results
    }

    private fun currentWebAuth(): AndroidWebAuth? = synchronized(activityLock) {
        attachedActivities.asReversed().firstOrNull { entry ->
            val act = entry.activityRef.get()
            act != null && !act.isFinishing && !act.isDestroyed && entry.webAuth != null
        }?.webAuth
    }

    private fun webAuthFor(activity: FragmentActivity): AndroidWebAuth? = synchronized(activityLock) {
        attachedActivities.firstOrNull { it.activityRef.get() === activity }?.webAuth
    }

    internal fun onWebAuthNewIntent(activity: FragmentActivity, dataString: String?) {
        webAuthFor(activity)?.onNewIntent(dataString)
    }

    internal fun onWebAuthPause(activity: FragmentActivity) {
        webAuthFor(activity)?.onPause()
    }

    internal fun onWebAuthResume(activity: FragmentActivity) {
        webAuthFor(activity)?.onResume()
    }

    internal fun onMainActivityResumed(isDeviceLocked: Boolean) {
        systemEventMonitor?.onResume(isDeviceLocked)
        wakeReporter()
    }

    internal fun onMainActivityStopped() {
        systemEventMonitor?.onStop()
    }

    internal fun handleSystemEvent(eventName: String) {
        val code = eventCodeForName(eventName) ?: return
        eventReporter(code)
    }

    /**
     * Called by Rust JNI (`android_platform_jni.rs`) with descriptor
     * `(JLjava/lang/String;Ljava/lang/String;[B)V`.
     * Never throws across the JNI boundary.
     */
    fun dispatchOp(opId: Long, method: String, argJson: String, bytes: ByteArray?) {
        val settled = AtomicBoolean(false)
        fun complete(
            status: Int,
            payload: ByteArray? = null,
            sysError: WireSystemError? = null,
            wipePayloadAfter: Boolean = false,
        ) {
            if (!settled.compareAndSet(false, true)) {
                if (wipePayloadAfter) payload?.fill(0)
                return
            }
            try {
                opCompleter(opId, status, payload, sysError?.domain, sysError?.code ?: 0)
            } catch (_: Throwable) {
                // Swallow so no exception crosses the JNI boundary.
            } finally {
                if (wipePayloadAfter) payload?.fill(0)
            }
        }

        try {
            if (closed.get()) {
                bytes?.fill(0)
                complete(OP_ERR_CANCELLED)
                return
            }
            when (method) {
                "applicationSupportDirectory" -> {
                    val path = supportDirectoryProvider()
                    complete(OP_OK, path.toByteArray(Charsets.UTF_8))
                }
                "pickOpenFile" -> dispatchPickOpenFile(argJson, ::complete)
                "pickSaveFile" -> dispatchPickSaveFile(argJson, ::complete)
                "readFile" -> dispatchReadFile(argJson, ::complete)
                "atomicReplace" -> dispatchAtomicReplace(argJson, bytes, ::complete)
                "writeNewFile" -> dispatchWriteNewFile(argJson, bytes, ::complete)
                "keychainPut" -> dispatchKeychainPut(argJson, bytes, ::complete)
                "keychainGet" -> dispatchKeychainGet(argJson, ::complete)
                "keychainDelete" -> dispatchKeychainDelete(argJson, ::complete)
                "keychainList" -> dispatchKeychainList(::complete)
                "biometricCapability" -> dispatchBiometricCapability(::complete)
                "clipboardWrite" -> dispatchClipboardWrite(argJson, ::complete)
                "clipboardClearIfToken" -> dispatchClipboardClearIfToken(argJson, ::complete)
                "clipboardReadImage" -> dispatchImageRead(argJson, method, ::complete)
                "pickPhotoImage" -> dispatchImageRead(argJson, method, ::complete)
                "captureCameraImage" -> dispatchImageRead(argJson, method, ::complete)
                "openURL" -> dispatchOpenUrl(argJson, ::complete)
                "openWebAuth" -> dispatchOpenWebAuth(argJson, ::complete)
                else -> {
                    bytes?.fill(0)
                    complete(OP_ERR_UNSUPPORTED)
                }
            }
        } catch (_: Throwable) {
            bytes?.fill(0)
            complete(OP_ERR_IO)
        }
    }

    /**
     * Called by Rust JNI (`android_platform_jni.rs`) with descriptor
     * `(Ljava/lang/String;Ljava/lang/String;)V`.
     * Never throws across the JNI boundary.
     */
    fun dispatchImmediate(method: String, arg: String) {
        try {
            if (closed.get()) return
            when (method) {
                "releaseReference" -> filePort.releaseReference(arg) {}
                "discardSaveGrant" -> filePort.discardSaveGrant(arg) {}
            }
        } catch (_: Throwable) {
            // Best-effort cleanup; never throw across JNI.
        }
    }

    private fun dispatchPickOpenFile(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        if (!hasActiveActivity()) {
            complete(OP_ERR_UNAVAILABLE, null, null, false)
            return
        }
        val extensions = parseJson(argJson)?.stringList("extensions") ?: emptyList()
        mainPoster(Runnable {
            if (!hasActiveActivity()) {
                complete(OP_ERR_UNAVAILABLE, null, null, false)
                return@Runnable
            }
            filePort.pickOpenFile(extensions) { result ->
                result.fold(
                    onSuccess = { selection ->
                        if (selection == null) {
                            complete(OP_OK, null, null, false)
                        } else {
                            complete(OP_OK, encodeFileSelectionJson(selection), null, false)
                        }
                    },
                    onFailure = { error -> completeFileError(error, complete) },
                )
            }
        })
    }

    private fun dispatchPickSaveFile(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        if (!hasActiveActivity()) {
            complete(OP_ERR_UNAVAILABLE, null, null, false)
            return
        }
        val obj = parseJson(argJson)
        val suggestedName = obj?.stringOrNull("suggestedName") ?: ""
        val extensions = obj?.stringList("extensions") ?: emptyList()
        mainPoster(Runnable {
            if (!hasActiveActivity()) {
                complete(OP_ERR_UNAVAILABLE, null, null, false)
                return@Runnable
            }
            filePort.pickSaveFile(suggestedName, extensions) { result ->
                result.fold(
                    onSuccess = { grant ->
                        if (grant == null) {
                            complete(OP_OK, null, null, false)
                        } else {
                            complete(OP_OK, encodeSaveGrantJson(grant), null, false)
                        }
                    },
                    onFailure = { error -> completeFileError(error, complete) },
                )
            }
        })
    }

    private fun dispatchReadFile(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val reference = obj?.stringOrNull("reference")
            ?: return complete(OP_ERR_INVALID_REFERENCE, null, null, false)
        val maxBytes = obj.longOrNull("maxBytes")
            ?: return complete(OP_ERR_IO, null, null, false)
        filePort.readFile(reference, maxBytes) { result ->
            result.fold(
                onSuccess = { map ->
                    val rawBytes = map["bytes"] as? ByteArray ?: ByteArray(0)
                    val identity = map["identity"] as? Map<*, *>
                    val writable = map["writable"] as? Boolean
                    val encoded = encodeReadFilePayload(identity, writable, rawBytes)
                    complete(OP_OK, encoded, null, true)
                },
                onFailure = { error -> completeFileError(error, complete) },
            )
        }
    }

    private fun dispatchAtomicReplace(
        argJson: String,
        bytes: ByteArray?,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val reference = obj?.stringOrNull("reference")
        if (reference == null || bytes == null) {
            bytes?.fill(0)
            complete(OP_ERR_INVALID_REFERENCE, null, null, false)
            return
        }
        filePort.atomicReplace(reference, bytes) { result ->
            result.fold(
                onSuccess = { identity ->
                    if (identity == null) {
                        complete(OP_OK, null, null, false)
                    } else {
                        complete(OP_OK, encodeIdentityJson(identity), null, false)
                    }
                },
                onFailure = { error -> completeFileError(error, complete) },
            )
        }
    }

    private fun dispatchWriteNewFile(
        argJson: String,
        bytes: ByteArray?,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val grant = obj?.stringOrNull("grant")
        if (grant == null || bytes == null) {
            bytes?.fill(0)
            complete(OP_ERR_IO, null, null, false)
            return
        }
        filePort.writeNewFile(grant, bytes) { result ->
            result.fold(
                onSuccess = { created ->
                    complete(OP_OK, encodeCreatedFileJson(created), null, false)
                },
                onFailure = { error -> completeFileError(error, complete) },
            )
        }
    }

    private fun dispatchKeychainPut(
        argJson: String,
        bytes: ByteArray?,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val account = obj?.stringOrNull("account")
        val policy = obj?.stringOrNull("policy")
        val prompt = obj?.stringOrNull("prompt") ?: ""
        if (account.isNullOrEmpty() || policy == null || bytes == null) {
            bytes?.fill(0)
            complete(OP_ERR_IO, null, null, false)
            return
        }
        if (policy == AndroidSecureStore.POLICY_BIOMETRY_CURRENT_SET && !hasActiveActivity()) {
            bytes.fill(0)
            complete(OP_ERR_UNAVAILABLE, null, null, false)
            return
        }
        secureStorePort.put(account, bytes, policy, prompt) { result ->
            result.fold(
                onSuccess = { complete(OP_OK, null, null, false) },
                onFailure = { error -> completeKeychainError(error, complete) },
            )
        }
    }

    private fun dispatchKeychainGet(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val account = obj?.stringOrNull("account")
        if (account.isNullOrEmpty()) {
            complete(OP_ERR_IO, null, null, false)
            return
        }
        val interactive = obj.optBoolean("interactive", false)
        val prompt = obj.stringOrNull("prompt") ?: ""
        secureStorePort.get(account, prompt, interactive) { result ->
            result.fold(
                onSuccess = { secret -> complete(OP_OK, secret, null, true) },
                onFailure = { error -> completeKeychainError(error, complete) },
            )
        }
    }

    private fun dispatchKeychainDelete(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val account = parseJson(argJson)?.stringOrNull("account")
        if (account.isNullOrEmpty()) {
            complete(OP_ERR_IO, null, null, false)
            return
        }
        secureStorePort.delete(account) { result ->
            result.fold(
                onSuccess = { complete(OP_OK, null, null, false) },
                onFailure = { error -> completeKeychainError(error, complete) },
            )
        }
    }

    private fun dispatchKeychainList(
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        secureStorePort.list { result ->
            result.fold(
                onSuccess = { accounts ->
                    val arr = JSONArray()
                    accounts.forEach(arr::put)
                    complete(OP_OK, arr.toString().toByteArray(Charsets.UTF_8), null, false)
                },
                onFailure = { error -> completeKeychainError(error, complete) },
            )
        }
    }

    private fun dispatchBiometricCapability(
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        secureStorePort.biometricCapability { result ->
            result.fold(
                onSuccess = { capability ->
                    if (capability.isEmpty() || capability == "unavailable") {
                        complete(OP_ERR_UNAVAILABLE, null, null, false)
                    } else {
                        complete(OP_OK, capability.toByteArray(Charsets.UTF_8), null, false)
                    }
                },
                onFailure = { error -> completeKeychainError(error, complete) },
            )
        }
    }

    private fun dispatchClipboardWrite(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val text = obj?.stringOrNull("text")
        val concealed = obj?.boolOrNull("concealed")
        if (text == null || concealed == null) {
            complete(OP_ERR_IO, null, null, false)
            return
        }
        mainPoster(Runnable {
            try {
                val token = clipboardPort.write(text, concealed)
                complete(OP_OK, token.toByteArray(Charsets.UTF_8), null, false)
            } catch (_: RuntimeException) {
                complete(OP_ERR_IO, null, null, false)
            }
        })
    }

    private fun dispatchClipboardClearIfToken(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val token = parseJson(argJson)?.stringOrNull("token")
        if (token.isNullOrEmpty()) {
            complete(OP_OK, "failed".toByteArray(Charsets.UTF_8), null, false)
            return
        }
        mainPoster(Runnable {
            val statusStr = try {
                when (clipboardPort.clearIfToken(token)) {
                    ClipboardClearResult.CLEARED -> "cleared"
                    ClipboardClearResult.OWNER_CHANGED -> "ownerChanged"
                    ClipboardClearResult.FAILED -> "failed"
                }
            } catch (_: RuntimeException) {
                "failed"
            }
            complete(OP_OK, statusStr.toByteArray(Charsets.UTF_8), null, false)
        })
    }

    private fun dispatchImageRead(
        argJson: String,
        method: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val maxEdgePx = obj?.intOrNull("maxEdgePx")
        val maxBytes = obj?.longOrNull("maxBytes")
        if (maxEdgePx == null || maxBytes == null || maxEdgePx <= 0 || maxBytes <= 0L) {
            complete(OP_ERR_IO, null, null, false)
            return
        }
        val onResult: (Result<ByteArray>) -> Unit = { result ->
            result.fold(
                onSuccess = { bytes -> complete(OP_OK, bytes, null, true) },
                onFailure = { error -> completeImageError(error, complete) },
            )
        }
        when (method) {
            "clipboardReadImage" -> imageCapturePort.clipboardReadImage(maxEdgePx, maxBytes, onResult)
            "pickPhotoImage" -> {
                if (!hasMediaActivity()) {
                    complete(OP_ERR_UNAVAILABLE, null, null, false)
                    return
                }
                mainPoster(Runnable {
                    if (!hasMediaActivity()) {
                        complete(OP_ERR_UNAVAILABLE, null, null, false)
                        return@Runnable
                    }
                    imageCapturePort.pickPhotoImage(maxEdgePx, maxBytes, onResult)
                })
            }
            "captureCameraImage" -> {
                if (!hasMediaActivity()) {
                    complete(OP_ERR_UNAVAILABLE, null, null, false)
                    return
                }
                mainPoster(Runnable {
                    if (!hasMediaActivity()) {
                        complete(OP_ERR_UNAVAILABLE, null, null, false)
                        return@Runnable
                    }
                    imageCapturePort.captureCameraImage(maxEdgePx, maxBytes, onResult)
                })
            }
        }
    }

    private fun dispatchOpenUrl(
        rawUrl: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        mainPoster(Runnable {
            val ok = try {
                externalUrlPort.open(rawUrl)
            } catch (_: RuntimeException) {
                false
            }
            complete(OP_OK, byteArrayOf(if (ok) 1 else 0), null, false)
        })
    }

    private fun dispatchOpenWebAuth(
        argJson: String,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val obj = parseJson(argJson)
        val authUrl = obj?.stringOrNull("authUrl") ?: ""
        val callbackScheme = obj?.stringOrNull("callbackScheme") ?: ""
        val initialPort = webAuthProvider()
        if (initialPort == null) {
            complete(OP_ERR_UNAVAILABLE, null, null, false)
            return
        }
        mainPoster(Runnable {
            val port = webAuthProvider()
            if (port == null) {
                complete(OP_ERR_UNAVAILABLE, null, null, false)
                return@Runnable
            }
            port.open(authUrl, callbackScheme) { result ->
                result.fold(
                    onSuccess = { callbackUri ->
                        complete(OP_OK, callbackUri.toByteArray(Charsets.UTF_8), null, false)
                    },
                    onFailure = { error -> completeWebAuthError(error, complete) },
                )
            }
        })
    }

    private fun completeFileError(
        error: Throwable,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        if (error is FileOpException) {
            complete(mapFileErrorStatus(error.code), null, extractSystemError(error.systemError), false)
        } else {
            complete(OP_ERR_IO, null, null, false)
        }
    }

    private fun completeKeychainError(
        error: Throwable,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        if (error is SecureStoreException) {
            complete(mapKeychainErrorStatus(error.code), null, extractSystemError(error.systemError), false)
        } else {
            complete(OP_ERR_IO, null, null, false)
        }
    }

    private fun completeImageError(
        error: Throwable,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        if (error is ImageReadException) {
            complete(mapImageErrorStatus(error.code), null, extractSystemError(error.systemError), false)
        } else {
            complete(OP_ERR_IO, null, null, false)
        }
    }

    private fun completeWebAuthError(
        error: Throwable,
        complete: (Int, ByteArray?, WireSystemError?, Boolean) -> Unit,
    ) {
        val code = if (error is WebAuthException) error.code else "failed"
        complete(mapWebAuthErrorStatus(code), null, null, false)
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        val app = appRef?.get()
        lifecycleCallbacks?.let { callbacks ->
            runCatching { app?.unregisterActivityLifecycleCallbacks(callbacks) }
        }
        lifecycleCallbacks = null
        val snapshot = synchronized(activityLock) {
            val copy = attachedActivities.toList()
            attachedActivities.clear()
            activeActivityRef = null
            copy
        }
        snapshot.forEach { entry ->
            entry.webAuth?.close()
            entry.results.cancelPending()
        }
        systemEventMonitor?.close()
        systemEventMonitor = null
        secureStorePort.close()
        onClose()
    }

    companion object {
        // Must match `crates/keeva_facade/src/android_platform_jni.rs`.
        const val OP_OK = 0
        const val OP_ERR_NOT_FOUND = 1
        const val OP_ERR_PERMISSION_DENIED = 2
        const val OP_ERR_ALREADY_EXISTS = 3
        const val OP_ERR_TOO_LARGE = 4
        const val OP_ERR_INVALID_REFERENCE = 5
        const val OP_ERR_UNSUPPORTED = 6
        const val OP_ERR_IO = 7
        const val OP_ERR_OUTCOME_UNCERTAIN = 8
        const val OP_ERR_CANCELLED = 10
        const val OP_ERR_UNAVAILABLE = 11
        const val OP_ERR_EMPTY = 13

        // Must match `nativeReportSystemEvent` in `android_platform_jni.rs`.
        const val EVENT_SCREEN_LOCKED = 0
        const val EVENT_WILL_SLEEP = 1
        const val EVENT_DID_WAKE = 2
        const val EVENT_APP_ACTIVATED = 3
        const val EVENT_APP_DEACTIVATED = 4

        private const val SAF_EXECUTOR_THREADS = 3

        @Volatile
        var shared: AndroidPlatformHost? = null
            private set

        @Volatile
        private var runtimeInitialized = false

        @JvmStatic
        external fun nativeInitRuntime(
            platformHost: AndroidPlatformHost,
            supportDir: String,
            locale: String,
        ): Boolean

        @JvmStatic
        external fun nativeShutdown()

        @JvmStatic
        external fun nativeSetLocale(locale: String)

        @JvmStatic
        external fun nativeReportSystemEvent(eventCode: Int)

        @JvmStatic
        external fun nativeWakeNow()

        @JvmStatic
        external fun nativeCompleteOp(
            opId: Long,
            status: Int,
            payload: ByteArray?,
            sysDomain: String?,
            sysCode: Int,
        )

        @Synchronized
        fun install(application: Application): AndroidPlatformHost {
            shared?.let { return it }
            val appContext = application.applicationContext
            // Load `libkeeva_facade.so` and initialize TLS verifier + cached `JavaVM` before `nativeInitRuntime`.
            SystemAutofillNative.ensureLoaded(appContext)

            val mainHandler = Handler(Looper.getMainLooper())
            val mainPoster: (Runnable) -> Unit = { runnable -> mainHandler.post(runnable) }
            val safExecutor: ExecutorService = Executors.newFixedThreadPool(SAF_EXECUTOR_THREADS)
            val imageExecutor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
                Thread(runnable, "keeva-image").apply { isDaemon = true }
            }

            lateinit var host: AndroidPlatformHost
            val safService = SafFileService(
                contentResolver = appContext.contentResolver,
                executor = safExecutor,
                mainHandler = mainHandler,
                pickerLauncher = { intent, onUri ->
                    val bridge = host.currentResultBridge(requireMedia = false)
                    if (bridge == null) {
                        throw FileOpException("unavailable")
                    }
                    bridge.launchDocumentPicker(intent, onUri)
                },
            )
            val secureStore = AndroidSecureStore(
                context = appContext,
                activityProvider = { host.currentActivity() },
                supportDirProvider = { appContext.noBackupFilesDir },
            )
            val clipboard = SharedClipboardHolder.shared(appContext)
            val externalUrl = AndroidExternalUrlOpener(appContext)
            val imageCapture = AndroidImageCaptureService(
                context = appContext,
                contentResolver = appContext.contentResolver,
                executor = imageExecutor,
                photoPickerLauncher = { onUri ->
                    val bridge = host.currentResultBridge(requireMedia = true)
                    if (bridge == null) {
                        onUri(null)
                    } else {
                        bridge.launchPhotoPicker(onUri)
                    }
                },
                cameraPermissionLauncher = { onResult ->
                    val bridge = host.currentResultBridge(requireMedia = true)
                    if (bridge == null) {
                        onResult(false)
                    } else {
                        bridge.requestCameraPermission(onResult)
                    }
                },
                cameraCaptureLauncher = { intent, onResult ->
                    val bridge = host.currentResultBridge(requireMedia = true)
                    if (bridge == null) {
                        onResult(Activity.RESULT_CANCELED, null)
                    } else {
                        bridge.launchCameraCapture(intent, onResult)
                    }
                },
                mainPoster = mainPoster,
            )

            host = AndroidPlatformHost(
                supportDirectoryProvider = { appContext.noBackupFilesDir.absolutePath },
                filePort = safService,
                secureStorePort = secureStore,
                clipboardPort = clipboard,
                externalUrlPort = externalUrl,
                imageCapturePort = imageCapture,
                webAuthProvider = { host.currentWebAuth() },
                hasActiveActivity = { host.currentActivity() != null },
                hasMediaActivity = { host.currentResultBridge(requireMedia = true) != null },
                mainPoster = mainPoster,
                opCompleter = { opId, status, payload, sysDomain, sysCode ->
                    nativeCompleteOp(opId, status, payload, sysDomain, sysCode)
                },
                eventReporter = { eventCode ->
                    if (runtimeInitialized) {
                        nativeReportSystemEvent(eventCode)
                    }
                },
                wakeReporter = { wakeNow() },
                onClose = {
                    safExecutor.shutdown()
                    imageExecutor.shutdown()
                },
            )
            host.registerLifecycle(application)
            host.systemEventMonitor = SystemEventMonitor(appContext) { eventName ->
                host.handleSystemEvent(eventName)
            }
            shared = host

            val locale = currentLocale(appContext.resources.configuration)
            runtimeInitialized = nativeInitRuntime(host, appContext.noBackupFilesDir.absolutePath, locale)
            return host
        }

        fun setLocale(config: Configuration) {
            if (!runtimeInitialized) return
            nativeSetLocale(currentLocale(config))
        }

        fun wakeNow() {
            if (!runtimeInitialized) return
            nativeWakeNow()
        }

        @Synchronized
        fun shutdown() {
            val current = shared ?: return
            shared = null
            val wasInit = runtimeInitialized
            runtimeInitialized = false
            current.close()
            if (wasInit) {
                nativeShutdown()
            }
        }

        internal fun currentLocale(config: Configuration?): String {
            val locale = config?.locales?.takeIf { !it.isEmpty }?.get(0) ?: Locale.getDefault()
            return locale?.toLanguageTag()?.takeIf { it.isNotBlank() } ?: "zh-CN"
        }

        internal fun eventCodeForName(name: String): Int? = when (name) {
            "screenLocked" -> EVENT_SCREEN_LOCKED
            "willSleep" -> EVENT_WILL_SLEEP
            "didWake" -> EVENT_DID_WAKE
            "appActivated" -> EVENT_APP_ACTIVATED
            "appDeactivated" -> EVENT_APP_DEACTIVATED
            else -> null
        }

        internal fun mapFileErrorStatus(code: String): Int = when (code) {
            "notFound" -> OP_ERR_NOT_FOUND
            "permissionDenied" -> OP_ERR_PERMISSION_DENIED
            "alreadyExists" -> OP_ERR_ALREADY_EXISTS
            "tooLarge" -> OP_ERR_TOO_LARGE
            "invalidReference" -> OP_ERR_INVALID_REFERENCE
            "unsupported" -> OP_ERR_UNSUPPORTED
            "io" -> OP_ERR_IO
            "outcomeUncertain" -> OP_ERR_OUTCOME_UNCERTAIN
            "cancelled" -> OP_ERR_CANCELLED
            "unavailable" -> OP_ERR_UNAVAILABLE
            else -> OP_ERR_IO
        }

        internal fun mapKeychainErrorStatus(code: String): Int = when (code) {
            "cancelled" -> OP_ERR_CANCELLED
            "notFound" -> OP_ERR_NOT_FOUND
            "unavailable" -> OP_ERR_UNAVAILABLE
            "unsupported" -> OP_ERR_UNSUPPORTED
            else -> OP_ERR_IO
        }

        internal fun mapImageErrorStatus(code: String): Int = when (code) {
            "empty" -> OP_ERR_EMPTY
            "tooLarge" -> OP_ERR_TOO_LARGE
            "permissionDenied" -> OP_ERR_PERMISSION_DENIED
            "cancelled" -> OP_ERR_CANCELLED
            "unavailable" -> OP_ERR_UNAVAILABLE
            "unsupported" -> OP_ERR_UNSUPPORTED
            else -> OP_ERR_IO
        }

        internal fun mapWebAuthErrorStatus(code: String): Int = when (code) {
            "cancelled" -> OP_ERR_CANCELLED
            "unsupported" -> OP_ERR_UNSUPPORTED
            else -> OP_ERR_IO
        }

        internal fun extractSystemError(map: Map<String, Any>?): WireSystemError? {
            if (map == null) return null
            val domain = map["domain"] as? String ?: return null
            val code = (map["code"] as? Number)?.toInt() ?: return null
            return WireSystemError(domain, code)
        }

        internal fun identityToJson(identity: Map<*, *>?): JSONObject? {
            if (identity == null) return null
            val scope = identity["scope"] as? String ?: return null
            val value = identity["value"] as? String ?: return null
            return JSONObject().put("scope", scope).put("value", value)
        }

        internal fun encodeIdentityJson(identity: Map<*, *>): ByteArray {
            val obj = identityToJson(identity) ?: return ByteArray(0)
            return obj.toString().toByteArray(Charsets.UTF_8)
        }

        internal fun encodeFileSelectionJson(selection: Map<String, Any?>): ByteArray {
            val obj = JSONObject()
                .put("reference", selection["reference"] as? String ?: "")
                .put("display_name", selection["displayName"] ?: JSONObject.NULL)
                .put("directory", selection["directory"] ?: JSONObject.NULL)
                .put("writable", selection["writable"] ?: JSONObject.NULL)
            return obj.toString().toByteArray(Charsets.UTF_8)
        }

        internal fun encodeSaveGrantJson(grant: Map<String, Any?>): ByteArray {
            val destIdentity = identityToJson(grant["destinationIdentity"] as? Map<*, *>)
            val obj = JSONObject()
                .put("token", grant["token"] as? String ?: "")
                .put("display_name", grant["displayName"] ?: JSONObject.NULL)
                .put("directory", grant["directory"] ?: JSONObject.NULL)
                .put("destination_identity", destIdentity ?: JSONObject.NULL)
            return obj.toString().toByteArray(Charsets.UTF_8)
        }

        internal fun encodeCreatedFileJson(created: Map<String, Any?>): ByteArray {
            val identity = identityToJson(created["identity"] as? Map<*, *>)
            val obj = JSONObject()
                .put("reference", created["reference"] as? String ?: "")
                .put("display_name", created["displayName"] ?: JSONObject.NULL)
                .put("directory", created["directory"] ?: JSONObject.NULL)
                .put("identity", identity ?: JSONObject.NULL)
            return obj.toString().toByteArray(Charsets.UTF_8)
        }

        /**
         * Encodes `readFile` response as `[4-byte LE meta len][UTF-8 JSON meta][raw file bytes]`.
         * Wipes [bytes] after copying.
         */
        internal fun encodeReadFilePayload(
            identity: Map<*, *>?,
            writable: Boolean?,
            bytes: ByteArray,
        ): ByteArray {
            val meta = JSONObject()
                .put("identity", identityToJson(identity) ?: JSONObject.NULL)
                .put("writable", writable ?: JSONObject.NULL)
            val metaBytes = meta.toString().toByteArray(Charsets.UTF_8)
            val out = ByteArray(4 + metaBytes.size + bytes.size)
            val len = metaBytes.size
            out[0] = (len and 0xFF).toByte()
            out[1] = ((len ushr 8) and 0xFF).toByte()
            out[2] = ((len ushr 16) and 0xFF).toByte()
            out[3] = ((len ushr 24) and 0xFF).toByte()
            System.arraycopy(metaBytes, 0, out, 4, len)
            System.arraycopy(bytes, 0, out, 4 + len, bytes.size)
            bytes.fill(0)
            return out
        }

        private fun parseJson(raw: String): JSONObject? = try {
            if (raw.isBlank()) JSONObject() else JSONObject(raw)
        } catch (_: JSONException) {
            null
        }

        private fun JSONObject.stringOrNull(key: String): String? =
            if (isNull(key)) null else opt(key) as? String

        private fun JSONObject.boolOrNull(key: String): Boolean? =
            if (isNull(key)) null else opt(key) as? Boolean

        private fun JSONObject.longOrNull(key: String): Long? =
            if (isNull(key)) null else (opt(key) as? Number)?.toLong()

        private fun JSONObject.intOrNull(key: String): Int? =
            if (isNull(key)) null else (opt(key) as? Number)?.toInt()

        private fun JSONObject.stringList(key: String): List<String> {
            val arr = optJSONArray(key) ?: return emptyList()
            return buildList(arr.length()) {
                for (i in 0 until arr.length()) {
                    if (!arr.isNull(i)) {
                        (arr.opt(i) as? String)?.let(::add)
                    }
                }
            }
        }
    }
}
