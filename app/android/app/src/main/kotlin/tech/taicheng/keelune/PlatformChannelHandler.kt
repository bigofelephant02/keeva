package tech.taicheng.keelune

import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal sealed interface DispatchResult {
    data class Success(val value: Any?) : DispatchResult
    data class Error(
        val code: String,
        val message: String? = null,
        val details: Any? = null,
    ) : DispatchResult
    data object NotImplemented : DispatchResult
}

internal class PlatformChannelHandler(
    private val supportDirectoryProvider: () -> String,
    private val filePort: FilePort? = null,
    private val secureStorePort: SecureStorePort? = null,
    private val clipboardPort: ClipboardPort? = null,
    private val externalUrlPort: ExternalUrlPort? = null,
    private val imageCapturePort: ImageCapturePort? = null,
    private val webAuthPort: WebAuthPort? = null,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private var eventSink: EventChannel.EventSink? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        dispatchAsync(call.method, call.arguments) { response ->
            when (response) {
                is DispatchResult.Success -> result.success(response.value)
                is DispatchResult.Error -> result.error(response.code, response.message, response.details)
                DispatchResult.NotImplemented -> result.notImplemented()
            }
        }
    }

    internal fun dispatchAsync(
        method: String,
        arguments: Any?,
        respond: (DispatchResult) -> Unit,
    ) {
        val args = arguments as? Map<*, *>
        when (method) {
            "applicationSupportDirectory" -> respond(DispatchResult.Success(supportDirectoryProvider()))
            "pickOpenFile" -> {
                val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
                val extensions = stringListArg(args, "allowedExtensions")
                port.pickOpenFile(extensions) { result -> respond(mapFileResult(result)) }
            }
            "pickSaveFile" -> {
                val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
                val suggestedName = args?.get("suggestedName") as? String ?: ""
                val extensions = stringListArg(args, "allowedExtensions")
                port.pickSaveFile(suggestedName, extensions) { result -> respond(mapFileResult(result)) }
            }
            "releaseReference" -> {
                val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
                val reference = args?.get("reference") as? String ?: ""
                port.releaseReference(reference) { result -> respond(mapUnitFileResult(result)) }
            }
            "readFile" -> {
                val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
                val reference = args?.get("reference") as? String ?: return respond(DispatchResult.Error("invalidReference"))
                val maxBytes = (args["maxBytes"] as? Number)?.toLong() ?: return respond(DispatchResult.Error("io"))
                port.readFile(reference, maxBytes) { result -> respond(mapFileResult(result)) }
            }
            "atomicReplace" -> {
                val bytes = args?.get("bytes") as? ByteArray
                val port = filePort
                if (port == null) {
                    bytes?.fill(0)
                    return respond(DispatchResult.Error("unsupported"))
                }
                val reference = args?.get("reference") as? String
                if (reference == null || bytes == null) {
                    bytes?.fill(0)
                    return respond(DispatchResult.Error("invalidReference"))
                }
                port.atomicReplace(reference, bytes) { result -> respond(mapFileResult(result)) }
            }
            "writeNewFile" -> {
                val bytes = args?.get("bytes") as? ByteArray
                val port = filePort
                if (port == null) {
                    bytes?.fill(0)
                    return respond(DispatchResult.Error("unsupported"))
                }
                val grant = args?.get("grant") as? String
                if (grant == null || bytes == null) {
                    bytes?.fill(0)
                    return respond(DispatchResult.Error("io"))
                }
                port.writeNewFile(grant, bytes) { result -> respond(mapFileResult(result)) }
            }
            "discardSaveGrant" -> {
                val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
                val grant = args?.get("grant") as? String ?: ""
                port.discardSaveGrant(grant) { result -> respond(mapUnitFileResult(result)) }
            }
            "keychainPut" -> {
                val bytes = args?.get("bytes") as? ByteArray
                val port = secureStorePort
                if (port == null) {
                    bytes?.fill(0)
                    return respond(DispatchResult.Error("unsupported"))
                }
                val account = args?.get("account") as? String
                val policy = args?.get("policy") as? String
                if (account.isNullOrEmpty() || bytes == null || policy == null) {
                    bytes?.fill(0)
                    return respond(DispatchResult.Error("failed"))
                }
                port.put(account, bytes, policy) { result -> respond(mapUnitKeychainResult(result)) }
            }
            "keychainGet" -> {
                val port = secureStorePort ?: return respond(DispatchResult.Error("unsupported"))
                val account = args?.get("account") as? String
                val prompt = args?.get("prompt") as? String ?: ""
                if (account.isNullOrEmpty()) return respond(DispatchResult.Error("notFound"))
                port.get(account, prompt) { result -> respond(mapKeychainResult(result)) }
            }
            "keychainDelete" -> {
                val port = secureStorePort ?: return respond(DispatchResult.Error("unsupported"))
                val account = args?.get("account") as? String
                if (account.isNullOrEmpty()) return respond(DispatchResult.Success(null))
                port.delete(account) { result -> respond(mapUnitKeychainResult(result)) }
            }
            "keychainList" -> {
                val port = secureStorePort ?: return respond(DispatchResult.Error("unsupported"))
                port.list { result -> respond(mapKeychainResult(result)) }
            }
            "biometricCapability" -> {
                val port = secureStorePort ?: return respond(DispatchResult.Error("unsupported"))
                port.biometricCapability { result -> respond(mapKeychainResult(result)) }
            }
            "clipboardWrite" -> {
                val port = clipboardPort ?: return respond(DispatchResult.Error("unsupported"))
                val text = args?.get("text") as? String ?: return respond(DispatchResult.Error("io"))
                val concealed = args["concealed"] as? Boolean ?: false
                try {
                    respond(DispatchResult.Success(port.write(text, concealed)))
                } catch (_: Throwable) {
                    respond(DispatchResult.Error("io"))
                }
            }
            "clipboardClearIfToken" -> {
                val port = clipboardPort ?: return respond(DispatchResult.Error("unsupported"))
                val token = args?.get("clipboardToken") as? String ?: ""
                try {
                    respond(DispatchResult.Success(port.clearIfToken(token)))
                } catch (_: Throwable) {
                    respond(DispatchResult.Error("io"))
                }
            }
            "openURL" -> {
                val port = externalUrlPort ?: return respond(DispatchResult.Error("unsupported"))
                val url = args?.get("url") as? String ?: ""
                respond(DispatchResult.Success(port.open(url)))
            }
            "openWebAuth" -> {
                val port = webAuthPort ?: return respond(DispatchResult.Error("unsupported"))
                val authUrl = args?.get("authUrl") as? String ?: ""
                val callbackScheme = args?.get("callbackScheme") as? String ?: ""
                port.open(authUrl, callbackScheme) { result -> respond(mapWebAuthResult(result)) }
            }
            "clipboardReadImage" -> dispatchImageRead(args, respond) { port, maxEdgePx, maxBytes, cb ->
                port.clipboardReadImage(maxEdgePx, maxBytes, cb)
            }
            "pickPhotoImage" -> dispatchImageRead(args, respond) { port, maxEdgePx, maxBytes, cb ->
                port.pickPhotoImage(maxEdgePx, maxBytes, cb)
            }
            "captureCameraImage" -> dispatchImageRead(args, respond) { port, maxEdgePx, maxBytes, cb ->
                port.captureCameraImage(maxEdgePx, maxBytes, cb)
            }
            // Desktop and non-Android capabilities: explicitly report unsupported.
            "createReference",
            "discardHandle",
            "localIpcListen",
            "localIpcStop",
            "localIpcSend",
            "localIpcClose",
            "captureScreenImage",
            "setMenuItems",
            "setStatusItem",
            "activateWindow",
            "hideWindow",
            "requestApplicationTermination",
            "revealInFileManager" -> respond(DispatchResult.Error("unsupported"))
            else -> respond(DispatchResult.NotImplemented)
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    internal fun emitSystemEvent(name: String): Boolean {
        if (name !in SYSTEM_EVENTS) return false
        val sink = eventSink ?: return false
        sink.success(name)
        return true
    }

    private fun dispatchImageRead(
        args: Map<*, *>?,
        respond: (DispatchResult) -> Unit,
        invoke: (ImageCapturePort, Int, Long, (Result<ByteArray>) -> Unit) -> Unit,
    ) {
        val port = imageCapturePort ?: return respond(DispatchResult.Error("unsupported"))
        val maxEdgePx = (args?.get("maxEdgePx") as? Number)?.toInt()
        val maxBytes = (args?.get("maxBytes") as? Number)?.toLong()
        if (maxEdgePx == null || maxBytes == null || maxEdgePx <= 0 || maxBytes <= 0L) {
            return respond(DispatchResult.Error("failed"))
        }
        invoke(port, maxEdgePx, maxBytes) { result -> respond(mapImageResult(result)) }
    }

    private fun stringListArg(args: Map<*, *>?, key: String): List<String> {
        val raw = args?.get(key) as? List<*> ?: return emptyList()
        return raw.filterIsInstance<String>()
    }

    private fun <T> mapFileResult(result: Result<T>): DispatchResult = result.fold(
        onSuccess = { value -> DispatchResult.Success(value) },
        onFailure = { error ->
            if (error is FileOpException) {
                DispatchResult.Error(error.code, details = error.systemError)
            } else {
                DispatchResult.Error("io")
            }
        },
    )

    private fun mapUnitFileResult(result: Result<Unit>): DispatchResult = result.fold(
        onSuccess = { DispatchResult.Success(null) },
        onFailure = { error ->
            if (error is FileOpException) {
                DispatchResult.Error(error.code, details = error.systemError)
            } else {
                DispatchResult.Error("io")
            }
        },
    )

    private fun <T> mapKeychainResult(result: Result<T>): DispatchResult = result.fold(
        onSuccess = { value -> DispatchResult.Success(value) },
        onFailure = { error ->
            if (error is SecureStoreException) {
                DispatchResult.Error(error.code, details = error.systemError)
            } else {
                DispatchResult.Error("failed")
            }
        },
    )

    private fun mapUnitKeychainResult(result: Result<Unit>): DispatchResult = result.fold(
        onSuccess = { DispatchResult.Success(null) },
        onFailure = { error ->
            if (error is SecureStoreException) {
                DispatchResult.Error(error.code, details = error.systemError)
            } else {
                DispatchResult.Error("failed")
            }
        },
    )

    private fun mapImageResult(result: Result<ByteArray>): DispatchResult = result.fold(
        onSuccess = { bytes -> DispatchResult.Success(bytes) },
        onFailure = { error ->
            if (error is ImageReadException) {
                DispatchResult.Error(error.code, details = error.systemError)
            } else {
                DispatchResult.Error("failed")
            }
        },
    )

    private fun mapWebAuthResult(result: Result<String>): DispatchResult = result.fold(
        onSuccess = { callbackUri -> DispatchResult.Success(callbackUri) },
        onFailure = { error ->
            DispatchResult.Error(if (error is WebAuthException) error.code else "failed")
        },
    )

    companion object {
        val SYSTEM_EVENTS: List<String> = listOf(
            "screenLocked",
            "willSleep",
            "didWake",
            "appActivated",
            "appDeactivated",
        )
    }
}
