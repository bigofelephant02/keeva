package tech.taicheng.keelune

internal class SecureStoreChannelDispatch(
    private val secureStorePort: SecureStorePort?,
) {
    fun dispatch(
        method: String,
        args: Map<*, *>?,
        respond: (DispatchResult) -> Unit,
    ): Boolean {
        when (method) {
            "keychainPut" -> {
                val bytes = args?.get("bytes") as? ByteArray
                val port = secureStorePort
                if (port == null) {
                    bytes?.fill(0)
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                val account = args?.get("account") as? String
                val policy = args?.get("policy") as? String
                val prompt = args?.get("prompt") as? String
                if (account.isNullOrEmpty() || bytes == null || policy == null || prompt == null) {
                    bytes?.fill(0)
                    respond(DispatchResult.Error("invalidArgument"))
                    return true
                }
                port.put(account, bytes, policy, prompt) { result -> respond(mapUnitKeychainResult(result)) }
                return true
            }
            "keychainGet" -> {
                val port = secureStorePort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                val account = args?.get("account") as? String
                val prompt = args?.get("prompt") as? String
                if (account.isNullOrEmpty() || prompt == null) {
                    respond(DispatchResult.Error("invalidArgument"))
                    return true
                }
                port.get(account, prompt) { result -> respond(mapKeychainResult(result)) }
                return true
            }
            "keychainDelete" -> {
                val port = secureStorePort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                val account = args?.get("account") as? String
                if (account.isNullOrEmpty()) {
                    respond(DispatchResult.Error("invalidArgument"))
                    return true
                }
                port.delete(account) { result -> respond(mapUnitKeychainResult(result)) }
                return true
            }
            "keychainList" -> {
                val port = secureStorePort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                port.list { result -> respond(mapKeychainResult(result)) }
                return true
            }
            "biometricCapability" -> {
                val port = secureStorePort ?: run {
                    respond(DispatchResult.Error("unsupported"))
                    return true
                }
                port.biometricCapability { result -> respond(mapKeychainResult(result)) }
                return true
            }
            else -> return false
        }
    }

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
}
