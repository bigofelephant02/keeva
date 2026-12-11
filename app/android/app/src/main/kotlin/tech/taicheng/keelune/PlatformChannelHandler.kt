package tech.taicheng.keelune

import io.flutter.plugin.common.EventChannel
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

internal class PlatformChannelHandler(
    private val supportDirectoryProvider: () -> String,
    filePort: FilePort? = null,
    secureStorePort: SecureStorePort? = null,
    clipboardPort: ClipboardPort? = null,
    externalUrlPort: ExternalUrlPort? = null,
    imageCapturePort: ImageCapturePort? = null,
    webAuthPort: WebAuthPort? = null,
    private val stateNotifier: StateChangeNotifier? = null,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val fileDispatch = FileChannelDispatch(filePort)
    private val secureStoreDispatch = SecureStoreChannelDispatch(secureStorePort)
    private val clipboardDispatch = ClipboardChannelDispatch(clipboardPort)
    private val imageCaptureDispatch = ImageCaptureChannelDispatch(imageCapturePort)
    private val externalNavigationDispatch = ExternalNavigationChannelDispatch(
        externalUrlPort = externalUrlPort,
        webAuthPort = webAuthPort,
    )
    private var eventSink: EventChannel.EventSink? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val replied = AtomicBoolean(false)
        dispatchAsync(call.method, call.arguments) { response ->
            if (!replied.compareAndSet(false, true)) return@dispatchAsync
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
        if (fileDispatch.dispatch(method, args, respond)) return
        if (secureStoreDispatch.dispatch(method, args, respond)) return
        if (clipboardDispatch.dispatch(method, args, respond)) return
        if (imageCaptureDispatch.dispatch(method, args, respond)) return
        if (externalNavigationDispatch.dispatch(method, args, respond)) return

        when (method) {
            "stateChanged" -> {
                // Notify other Flutter engines in this process to re-read shared Rust state.
                stateNotifier?.notifyOthers(this)
                respond(DispatchResult.Success(null))
            }
            "applicationSupportDirectory" -> respond(DispatchResult.Success(supportDirectoryProvider()))
            // Desktop and non-Android capabilities: explicitly report unsupported.
            "createReference",
            "discardHandle",
            "localIpcListen",
            "localIpcStop",
            "localIpcSend",
            "localIpcClose",
            "captureScreenImage",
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

    internal fun emitStateChanged(): Boolean {
        val sink = eventSink ?: return false
        sink.success(mapOf("event" to "stateChanged"))
        return true
    }

    internal fun emitSystemEvent(name: String): Boolean {
        if (name !in SYSTEM_EVENTS) return false
        val sink = eventSink ?: return false
        sink.success(name)
        return true
    }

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
