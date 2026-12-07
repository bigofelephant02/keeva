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
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private var eventSink: EventChannel.EventSink? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (val response = dispatch(call.method, call.arguments)) {
            is DispatchResult.Success -> result.success(response.value)
            is DispatchResult.Error -> result.error(response.code, response.message, response.details)
            DispatchResult.NotImplemented -> result.notImplemented()
        }
    }

    internal fun dispatch(method: String, arguments: Any?): DispatchResult {
        val _unused = arguments
        return when (method) {
            "applicationSupportDirectory" -> DispatchResult.Success(supportDirectoryProvider())
            // TODO(A2): SAF file picker, bounded read, reference release, new file, and replace.
            "pickOpenFile",
            "pickSaveFile",
            "releaseReference",
            "readFile",
            "atomicReplace",
            "writeNewFile",
            "discardSaveGrant",
            // TODO(A3): Keystore store, biometric query, clipboard, and external URL opening.
            "keychainPut",
            "keychainGet",
            "keychainDelete",
            "keychainList",
            "biometricCapability",
            "clipboardWrite",
            "clipboardClearIfToken",
            "openURL",
            // TODO(A4): Mobile clipboard image read or explicit unsupported status.
            "clipboardReadImage",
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
            "revealInFileManager" -> DispatchResult.Error("unsupported")
            else -> DispatchResult.NotImplemented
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
