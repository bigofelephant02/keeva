package tech.taicheng.keelune

internal class ImageCaptureChannelDispatch(
    private val imageCapturePort: ImageCapturePort?,
) {
    fun dispatch(
        method: String,
        args: Map<*, *>?,
        respond: (DispatchResult) -> Unit,
    ): Boolean {
        when (method) {
            "clipboardReadImage" -> {
                dispatchImageRead(args, respond) { port, maxEdgePx, maxBytes, cb ->
                    port.clipboardReadImage(maxEdgePx, maxBytes, cb)
                }
                return true
            }
            "pickPhotoImage" -> {
                dispatchImageRead(args, respond) { port, maxEdgePx, maxBytes, cb ->
                    port.pickPhotoImage(maxEdgePx, maxBytes, cb)
                }
                return true
            }
            "captureCameraImage" -> {
                dispatchImageRead(args, respond) { port, maxEdgePx, maxBytes, cb ->
                    port.captureCameraImage(maxEdgePx, maxBytes, cb)
                }
                return true
            }
            else -> return false
        }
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
}
