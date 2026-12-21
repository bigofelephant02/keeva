package tech.taicheng.keeva

import android.content.pm.SigningInfo
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.domerrors.ConstraintError
import androidx.credentials.exceptions.domerrors.InvalidStateError
import androidx.credentials.exceptions.domerrors.NotAllowedError
import androidx.credentials.exceptions.domerrors.NotSupportedError
import androidx.credentials.exceptions.publickeycredential.CreatePublicKeyCredentialDomException
import androidx.credentials.exceptions.publickeycredential.GetPublicKeyCredentialDomException
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.Base64

data class PasskeyBridgeRequest(
    val requestJson: String,
    val clientDataHashB64: String? = null,
    val appId: String? = null,
    val rawVerifiedOrigin: String? = null,
    val apkCertSha256B64: String? = null,
)

data class PasskeyAssertCandidateItem(
    val token: String,
    val entryTitle: String,
    val rpId: String,
    val username: String,
    val userDisplayName: String? = null,
    val credentialId: String,
    val requiresConfirmation: Boolean,
)

sealed interface PasskeyQueryAssertResponse {
    data class Locked(val hasTargetVault: Boolean) : PasskeyQueryAssertResponse
    data class Error(val error: String) : PasskeyQueryAssertResponse
    data class Candidates(
        val rpId: String,
        val originLabel: String,
        val appId: String? = null,
        val originVerifiedByBrowser: Boolean,
        val items: List<PasskeyAssertCandidateItem>,
    ) : PasskeyQueryAssertResponse
}

sealed interface PasskeyConfirmAssertResponse {
    data class Confirmed(val confirmationToken: String) : PasskeyConfirmAssertResponse
    data class Error(val error: String) : PasskeyConfirmAssertResponse
}

sealed interface PasskeySignAssertResponse {
    data class Signed(val authenticationResponseJson: String) : PasskeySignAssertResponse
    data class NeedsConfirmation(
        val rpId: String,
        val appId: String? = null,
        val entryTitle: String,
        val username: String,
    ) : PasskeySignAssertResponse

    data class Error(val error: String) : PasskeySignAssertResponse
}

sealed interface PasskeyBeginCreateResponse {
    data class Locked(
        val hasTargetVault: Boolean,
        val rpId: String,
        val username: String,
    ) : PasskeyBeginCreateResponse

    data class Ready(
        val rpId: String,
        val username: String,
        val userDisplayName: String? = null,
    ) : PasskeyBeginCreateResponse

    data class Blocked(val reason: String) : PasskeyBeginCreateResponse
    data class Error(val error: String) : PasskeyBeginCreateResponse
}

sealed interface PasskeyTakeCreateResponse {
    data class Ready(val registrationResponseJson: String) : PasskeyTakeCreateResponse
    data class Error(val error: String) : PasskeyTakeCreateResponse
}

internal interface PasskeyBackend {
    fun passkeyQueryAssert(request: PasskeyBridgeRequest, nowMs: Long): PasskeyQueryAssertResponse
    fun passkeyConfirmAssert(token: String, nowMs: Long): PasskeyConfirmAssertResponse
    fun passkeySignAssert(
        token: String,
        confirmationToken: String?,
        nowMs: Long,
    ): PasskeySignAssertResponse

    fun passkeyBeginCreateStatus(
        request: PasskeyBridgeRequest,
        nowMs: Long,
    ): PasskeyBeginCreateResponse

    fun passkeyTakeCreateResponse(sessionId: String, nowMs: Long): PasskeyTakeCreateResponse
    fun passkeyClear()
}

internal object PasskeyProtocol {
    fun encodeBytesB64Url(bytes: ByteArray?): String? {
        if (bytes == null || bytes.isEmpty()) return null
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }

    fun sha256B64Url(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
    }

    fun extractApkSigningCertSha256B64(signingInfo: SigningInfo?): String? {
        if (signingInfo == null || signingInfo.hasMultipleSigners()) return null
        val signers = signingInfo.apkContentsSigners
        if (signers.isNullOrEmpty()) return null
        val certBytes = signers[0]?.toByteArray() ?: return null
        if (certBytes.isEmpty()) return null
        return sha256B64Url(certBytes)
    }

    fun encodeRequestJson(request: PasskeyBridgeRequest): String {
        val json = JSONObject()
        json.put("requestJson", request.requestJson)
        if (!request.clientDataHashB64.isNullOrEmpty()) {
            json.put("clientDataHashB64", request.clientDataHashB64)
        }
        if (!request.appId.isNullOrEmpty()) {
            json.put("appId", request.appId)
        }
        if (!request.rawVerifiedOrigin.isNullOrEmpty()) {
            json.put("rawVerifiedOrigin", request.rawVerifiedOrigin)
        }
        if (!request.apkCertSha256B64.isNullOrEmpty()) {
            json.put("apkCertSha256B64", request.apkCertSha256B64)
        }
        return json.toString()
    }

    fun decodeQueryAssertResponse(rawJson: String): PasskeyQueryAssertResponse {
        return try {
            val json = JSONObject(rawJson)
            when (json.optString("status")) {
                "locked" -> PasskeyQueryAssertResponse.Locked(
                    hasTargetVault = json.optBoolean("hasTargetVault", false),
                )
                "candidates" -> {
                    val itemsArray = json.optJSONArray("items") ?: JSONArray()
                    val items = buildList {
                        for (i in 0 until itemsArray.length()) {
                            val row = itemsArray.optJSONObject(i) ?: continue
                            val token = row.optString("token", "")
                            if (token.isEmpty()) continue
                            add(
                                PasskeyAssertCandidateItem(
                                    token = token,
                                    entryTitle = row.optString("entryTitle", ""),
                                    rpId = row.optString("rpId", ""),
                                    username = row.optString("username", ""),
                                    userDisplayName = row.optNullableString("userDisplayName"),
                                    credentialId = row.optString("credentialId", ""),
                                    requiresConfirmation = row.optBoolean("requiresConfirmation", true),
                                ),
                            )
                        }
                    }
                    PasskeyQueryAssertResponse.Candidates(
                        rpId = json.optString("rpId", ""),
                        originLabel = json.optString("originLabel", ""),
                        appId = json.optNullableString("appId"),
                        originVerifiedByBrowser = json.optBoolean("originVerifiedByBrowser", false),
                        items = items,
                    )
                }
                "error" -> PasskeyQueryAssertResponse.Error(
                    error = json.optString("error", "unavailable"),
                )
                else -> PasskeyQueryAssertResponse.Error(error = "unavailable")
            }
        } catch (_: Throwable) {
            PasskeyQueryAssertResponse.Error(error = "unavailable")
        }
    }

    fun decodeConfirmAssertResponse(rawJson: String): PasskeyConfirmAssertResponse {
        return try {
            val json = JSONObject(rawJson)
            when (json.optString("status")) {
                "confirmed" -> {
                    val token = json.optString("confirmationToken", "")
                    if (token.isEmpty()) {
                        PasskeyConfirmAssertResponse.Error("unavailable")
                    } else {
                        PasskeyConfirmAssertResponse.Confirmed(token)
                    }
                }
                "error" -> PasskeyConfirmAssertResponse.Error(
                    json.optString("error", "unavailable"),
                )
                else -> PasskeyConfirmAssertResponse.Error("unavailable")
            }
        } catch (_: Throwable) {
            PasskeyConfirmAssertResponse.Error("unavailable")
        }
    }

    fun decodeSignAssertResponse(rawJson: String): PasskeySignAssertResponse {
        return try {
            val json = JSONObject(rawJson)
            when (json.optString("status")) {
                "signed" -> {
                    val responseJson = json.optString("authenticationResponseJson", "")
                    if (responseJson.isEmpty()) {
                        PasskeySignAssertResponse.Error("unavailable")
                    } else {
                        PasskeySignAssertResponse.Signed(responseJson)
                    }
                }
                "needsConfirmation" -> PasskeySignAssertResponse.NeedsConfirmation(
                    rpId = json.optString("rpId", ""),
                    appId = json.optNullableString("appId"),
                    entryTitle = json.optString("entryTitle", ""),
                    username = json.optString("username", ""),
                )
                "error" -> PasskeySignAssertResponse.Error(
                    json.optString("error", "unavailable"),
                )
                else -> PasskeySignAssertResponse.Error("unavailable")
            }
        } catch (_: Throwable) {
            PasskeySignAssertResponse.Error("unavailable")
        }
    }

    fun decodeBeginCreateResponse(rawJson: String): PasskeyBeginCreateResponse {
        return try {
            val json = JSONObject(rawJson)
            when (json.optString("status")) {
                "locked" -> PasskeyBeginCreateResponse.Locked(
                    hasTargetVault = json.optBoolean("hasTargetVault", false),
                    rpId = json.optString("rpId", ""),
                    username = json.optString("username", ""),
                )
                "ready" -> PasskeyBeginCreateResponse.Ready(
                    rpId = json.optString("rpId", ""),
                    username = json.optString("username", ""),
                    userDisplayName = json.optNullableString("userDisplayName"),
                )
                "blocked" -> PasskeyBeginCreateResponse.Blocked(
                    reason = json.optString("reason", "saveBlocked"),
                )
                "error" -> PasskeyBeginCreateResponse.Error(
                    error = json.optString("error", "unavailable"),
                )
                else -> PasskeyBeginCreateResponse.Error("unavailable")
            }
        } catch (_: Throwable) {
            PasskeyBeginCreateResponse.Error("unavailable")
        }
    }

    fun decodeTakeCreateResponse(rawJson: String): PasskeyTakeCreateResponse {
        return try {
            val json = JSONObject(rawJson)
            when (json.optString("status")) {
                "ready" -> {
                    val responseJson = json.optString("registrationResponseJson", "")
                    if (responseJson.isEmpty()) {
                        PasskeyTakeCreateResponse.Error("unavailable")
                    } else {
                        PasskeyTakeCreateResponse.Ready(responseJson)
                    }
                }
                "error" -> PasskeyTakeCreateResponse.Error(
                    json.optString("error", "unavailable"),
                )
                else -> PasskeyTakeCreateResponse.Error("unavailable")
            }
        } catch (_: Throwable) {
            PasskeyTakeCreateResponse.Error("unavailable")
        }
    }

    fun outcomeFromError(error: String): Map<String, Any?> = mapOf(
        "status" to "error",
        "error" to error,
    )

    fun mapBeginCreateException(
        code: String,
        isBlockReason: Boolean,
        string: (Int) -> String,
    ): CreateCredentialException = when (code) {
        "unsupportedAlgorithm" -> CreatePublicKeyCredentialDomException(
            NotSupportedError(),
            string(R.string.passkey_error_unsupported_algorithm),
        )
        "excludedCredential" -> CreatePublicKeyCredentialDomException(
            InvalidStateError(),
            string(R.string.passkey_error_excluded),
        )
        "readOnly" -> CreateCredentialUnsupportedException(
            string(R.string.passkey_error_readonly),
        )
        "offlineCache" -> CreateCredentialUnsupportedException(
            string(R.string.passkey_error_offline),
        )
        "draftActive", "saveBlocked" -> CreatePublicKeyCredentialDomException(
            ConstraintError(),
            string(R.string.passkey_error_blocked),
        )
        "invalidRequest", "rpIdMismatch", "invalidOrigin" -> CreatePublicKeyCredentialDomException(
            NotAllowedError(),
            string(R.string.passkey_error_invalid),
        )
        else -> if (isBlockReason) {
            CreateCredentialUnsupportedException(string(R.string.passkey_error_blocked))
        } else {
            CreatePublicKeyCredentialDomException(
                NotAllowedError(),
                string(R.string.passkey_error_invalid),
            )
        }
    }

    fun mapGetException(code: String, message: String? = null): GetCredentialException = when (code) {
        "unsupportedAlgorithm" -> GetPublicKeyCredentialDomException(NotSupportedError(), message)
        "excludedCredential" -> GetPublicKeyCredentialDomException(InvalidStateError(), message)
        else -> GetPublicKeyCredentialDomException(NotAllowedError(), message)
    }

    fun mapCreateException(code: String, message: String? = null): CreateCredentialException =
        when (code) {
            "unsupportedAlgorithm" -> CreatePublicKeyCredentialDomException(
                NotSupportedError(),
                message,
            )
            "excludedCredential" -> CreatePublicKeyCredentialDomException(
                InvalidStateError(),
                message,
            )
            "readOnly", "offlineCache" -> CreateCredentialUnsupportedException(message)
            "draftActive", "saveBlocked", "readbackUncertain" -> CreatePublicKeyCredentialDomException(
                ConstraintError(),
                message,
            )
            else -> CreatePublicKeyCredentialDomException(NotAllowedError(), message)
        }

    private fun JSONObject.optNullableString(key: String): String? =
        if (has(key) && !isNull(key)) getString(key) else null
}
