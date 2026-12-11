package tech.taicheng.keelune

internal class FileChannelDispatch(
    private val filePort: FilePort?,
) {
    fun dispatch(
        method: String,
        args: Map<*, *>?,
        respond: (DispatchResult) -> Unit,
    ): Boolean {
        when (method) {
            "pickOpenFile" -> handlePickOpen(args, respond)
            "pickSaveFile" -> handlePickSave(args, respond)
            "releaseReference" -> handleReleaseReference(args, respond)
            "readFile" -> handleReadFile(args, respond)
            "atomicReplace" -> handleAtomicReplace(args, respond)
            "writeNewFile" -> handleWriteNewFile(args, respond)
            "discardSaveGrant" -> handleDiscardSaveGrant(args, respond)
            else -> return false
        }
        return true
    }

    private fun handlePickOpen(args: Map<*, *>?, respond: (DispatchResult) -> Unit) {
        val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
        port.pickOpenFile(stringListArg(args, "allowedExtensions")) { respond(mapFileResult(it)) }
    }

    private fun handlePickSave(args: Map<*, *>?, respond: (DispatchResult) -> Unit) {
        val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
        val suggestedName = args?.get("suggestedName") as? String ?: ""
        port.pickSaveFile(suggestedName, stringListArg(args, "allowedExtensions")) {
            respond(mapFileResult(it))
        }
    }

    private fun handleReleaseReference(args: Map<*, *>?, respond: (DispatchResult) -> Unit) {
        val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
        val reference = args?.get("reference") as? String ?: ""
        port.releaseReference(reference) { respond(mapUnitFileResult(it)) }
    }

    private fun handleReadFile(args: Map<*, *>?, respond: (DispatchResult) -> Unit) {
        val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
        val reference = args?.get("reference") as? String
            ?: return respond(DispatchResult.Error("invalidReference"))
        val maxBytes = (args["maxBytes"] as? Number)?.toLong()
            ?: return respond(DispatchResult.Error("io"))
        port.readFile(reference, maxBytes) { respond(mapFileResult(it)) }
    }

    private fun handleAtomicReplace(args: Map<*, *>?, respond: (DispatchResult) -> Unit) {
        val bytes = args?.get("bytes") as? ByteArray
        val port = filePort ?: run {
            bytes?.fill(0)
            return respond(DispatchResult.Error("unsupported"))
        }
        val reference = args?.get("reference") as? String
        if (reference == null || bytes == null) {
            bytes?.fill(0)
            return respond(DispatchResult.Error("invalidReference"))
        }
        port.atomicReplace(reference, bytes) { respond(mapFileResult(it)) }
    }

    private fun handleWriteNewFile(args: Map<*, *>?, respond: (DispatchResult) -> Unit) {
        val bytes = args?.get("bytes") as? ByteArray
        val port = filePort ?: run {
            bytes?.fill(0)
            return respond(DispatchResult.Error("unsupported"))
        }
        val grant = args?.get("grant") as? String
        if (grant == null || bytes == null) {
            bytes?.fill(0)
            return respond(DispatchResult.Error("io"))
        }
        port.writeNewFile(grant, bytes) { respond(mapFileResult(it)) }
    }

    private fun handleDiscardSaveGrant(args: Map<*, *>?, respond: (DispatchResult) -> Unit) {
        val port = filePort ?: return respond(DispatchResult.Error("unsupported"))
        val grant = args?.get("grant") as? String ?: ""
        port.discardSaveGrant(grant) { respond(mapUnitFileResult(it)) }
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
}
