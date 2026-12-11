package tech.taicheng.keelune

internal class ExternalNavigationChannelDispatch(
    private val externalUrlPort: ExternalUrlPort?,
    private val webAuthPort: WebAuthPort?,
) {
    fun dispatch(
        method: String,
        args: Map<*, *>?,
        respond: (DispatchResult) -> Unit,
    ): Boolean {
        when (method) {
            "openURL" -> {
                val port = externalUrlPort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                val url = args?.get("url") as? String ?: ""
                respond(DispatchResult.Success(port.open(url)))
                return true
            }
            "openWebAuth" -> {
                val port = webAuthPort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                val authUrl = args?.get("authUrl") as? String ?: ""
                val callbackScheme = args?.get("callbackScheme") as? String ?: ""
                port.open(authUrl, callbackScheme) { result -> respond(mapWebAuthResult(result)) }
                return true
            }
            else -> return false
        }
    }

    private fun mapWebAuthResult(result: Result<String>): DispatchResult = result.fold(
        onSuccess = { callbackUri -> DispatchResult.Success(callbackUri) },
        onFailure = { error ->
            DispatchResult.Error(if (error is WebAuthException) error.code else "failed")
        },
    )
}
