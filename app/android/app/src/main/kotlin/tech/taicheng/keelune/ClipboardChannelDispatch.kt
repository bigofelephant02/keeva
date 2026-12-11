package tech.taicheng.keelune

internal class ClipboardChannelDispatch(
    private val clipboardPort: ClipboardPort?,
) {
    fun dispatch(
        method: String,
        args: Map<*, *>?,
        respond: (DispatchResult) -> Unit,
    ): Boolean {
        when (method) {
            "clipboardWrite" -> {
                val port = clipboardPort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                val text = args?.get("text") as? String
                val concealed = args?.get("concealed") as? Boolean
                if (text == null || concealed == null) {
                    respond(DispatchResult.Error("invalidArgument"))
                    return true
                }
                try {
                    respond(DispatchResult.Success(port.write(text, concealed)))
                } catch (_: RuntimeException) {
                    respond(DispatchResult.Error("io"))
                }
                return true
            }
            "clipboardClearIfToken" -> {
                val port = clipboardPort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                val token = args?.get("clipboardToken") as? String
                if (token.isNullOrEmpty()) {
                    respond(DispatchResult.Success("failed"))
                    return true
                }
                try {
                    val result = when (port.clearIfToken(token)) {
                        ClipboardClearResult.CLEARED -> DispatchResult.Success("cleared")
                        ClipboardClearResult.OWNER_CHANGED -> DispatchResult.Success("ownerChanged")
                        ClipboardClearResult.FAILED -> DispatchResult.Success("failed")
                    }
                    respond(result)
                } catch (_: RuntimeException) {
                    respond(DispatchResult.Success("failed"))
                }
                return true
            }
            else -> return false
        }
    }
}
