package tech.taicheng.keeva

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Parcelable
import android.service.autofill.Dataset
import android.service.autofill.Field
import android.view.autofill.AutofillId
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import androidx.annotation.RequiresApi
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PasswordCredential
import androidx.credentials.PublicKeyCredential
import androidx.credentials.provider.BeginGetCredentialResponse
import androidx.credentials.provider.BeginGetPasswordOption
import androidx.credentials.provider.BeginGetPublicKeyCredentialOption
import androidx.credentials.provider.PasswordCredentialEntry
import androidx.credentials.provider.PendingIntentHandler
import androidx.credentials.provider.PublicKeyCredentialEntry
import java.util.concurrent.atomic.AtomicInteger

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private object Api33AutofillIntentCompat {
    fun getAutofillIdExtra(intent: Intent, name: String): AutofillId? =
        intent.getParcelableExtra(name, AutofillId::class.java)

    fun setFieldValue(builder: Dataset.Builder, id: AutofillId, value: AutofillValue) {
        builder.setField(id, Field.Builder().setValue(value).build())
    }
}

internal data class FillIntentSpec(
    val targetActivity: Class<*>,
    val requestCode: Int,
    val flags: Int,
    val action: String? = null,
    val identifier: String? = null,
    val mode: String,
    val appId: String? = null,
    val webDomain: String? = null,
    val webScheme: String? = null,
    val rawCallingOrigin: String? = null,
    val fieldSet: String = SystemFillFieldSet.USERNAME_PASSWORD.wire,
    val requireUsernameAndPassword: Boolean = false,
    val targetLabel: String? = null,
    val entryToken: String? = null,
    val confirmationToken: String? = null,
    val usernameId: AutofillId? = null,
    val passwordId: AutofillId? = null,
    val otpId: AutofillId? = null,
    val passkeyRequestJson: String? = null,
    val passkeyClientDataHashB64: String? = null,
    val passkeyApkCertSha256B64: String? = null,
    val passkeyRpId: String? = null,
    val passkeyUsername: String? = null,
) {
    fun toPendingMapFields(): Map<String, Any?> = AutofillIntentContract.buildPendingMap(
        mode = mode,
        appId = appId,
        webDomain = webDomain,
        webScheme = webScheme,
        rawCallingOrigin = rawCallingOrigin,
        fieldSet = fieldSet,
        requireUsernameAndPassword = requireUsernameAndPassword,
        entryToken = entryToken,
        targetLabel = targetLabel,
        requestJson = passkeyRequestJson,
        clientDataHashB64 = passkeyClientDataHashB64,
        apkCertSha256B64 = passkeyApkCertSha256B64,
        rpId = passkeyRpId,
        username = passkeyUsername,
    )

    fun toIntent(context: Context): Intent = Intent(context, targetActivity).apply {
        if (!this@FillIntentSpec.action.isNullOrEmpty()) {
            action = this@FillIntentSpec.action
        }
        if (!this@FillIntentSpec.identifier.isNullOrEmpty()) {
            identifier = this@FillIntentSpec.identifier
        }
        putExtra(AutofillIntentContract.EXTRA_MODE, mode)
        putExtra(AutofillIntentContract.EXTRA_APP_ID, appId)
        putExtra(AutofillIntentContract.EXTRA_WEB_DOMAIN, webDomain)
        putExtra(AutofillIntentContract.EXTRA_WEB_SCHEME, webScheme)
        putExtra(AutofillIntentContract.EXTRA_RAW_CALLING_ORIGIN, rawCallingOrigin)
        putExtra(AutofillIntentContract.EXTRA_FIELD_SET, fieldSet)
        putExtra(
            AutofillIntentContract.EXTRA_REQUIRE_USERNAME_AND_PASSWORD,
            requireUsernameAndPassword,
        )
        putExtra(AutofillIntentContract.EXTRA_TARGET_LABEL, targetLabel)
        putExtra(AutofillIntentContract.EXTRA_ENTRY_TOKEN, entryToken)
        if (confirmationToken != null) {
            putExtra(AutofillIntentContract.EXTRA_CONFIRMATION_TOKEN, confirmationToken)
        }
        if (usernameId != null) {
            putExtra(AutofillIntentContract.EXTRA_USERNAME_ID, usernameId)
        }
        if (passwordId != null) {
            putExtra(AutofillIntentContract.EXTRA_PASSWORD_ID, passwordId)
        }
        if (otpId != null) {
            putExtra(AutofillIntentContract.EXTRA_OTP_ID, otpId)
        }
        if (passkeyRequestJson != null) {
            putExtra(AutofillIntentContract.EXTRA_PASSKEY_REQUEST_JSON, passkeyRequestJson)
        }
        if (passkeyClientDataHashB64 != null) {
            putExtra(
                AutofillIntentContract.EXTRA_PASSKEY_CLIENT_DATA_HASH_B64,
                passkeyClientDataHashB64,
            )
        }
        if (passkeyApkCertSha256B64 != null) {
            putExtra(
                AutofillIntentContract.EXTRA_PASSKEY_APK_CERT_SHA256_B64,
                passkeyApkCertSha256B64,
            )
        }
        if (passkeyRpId != null) {
            putExtra(AutofillIntentContract.EXTRA_PASSKEY_RP_ID, passkeyRpId)
        }
        if (passkeyUsername != null) {
            putExtra(AutofillIntentContract.EXTRA_PASSKEY_USERNAME, passkeyUsername)
        }
    }
}

internal data class CredentialAuthSourceContext(
    val appId: String? = null,
    val rawCallingOrigin: String? = null,
    val fieldSet: String = SystemFillFieldSet.USERNAME_PASSWORD.wire,
    val requireUsernameAndPassword: Boolean = true,
    val targetLabel: String? = null,
)

internal interface CredentialAuthHost {
    fun hasPasswordOption(): Boolean
    fun readSourceContext(): CredentialAuthSourceContext
    fun fallbackTitle(): String
    fun createCredentialAuthResult(
        spec: FillIntentSpec,
        entryTitle: String,
        displayName: String?,
    ): Intent?
}

internal object FillPendingIntentAllocator {
    private const val ACTION_FILL_PREFIX = "tech.taicheng.keeva.autofill.FILL"
    private const val IDENTIFIER_PREFIX = "keeva-fill"
    private const val INITIAL_REQUEST_CODE = 10_000

    internal val requestCodeSeq = AtomicInteger(INITIAL_REQUEST_CODE)

    fun nextRequestCode(): Int = requestCodeSeq.updateAndGet { current ->
        if (current >= Int.MAX_VALUE) INITIAL_REQUEST_CODE else current + 1
    }

    fun intentAction(requestCode: Int): String = "$ACTION_FILL_PREFIX.$requestCode"

    fun intentIdentifier(requestCode: Int): String = "$IDENTIFIER_PREFIX-$requestCode"
}

internal object AutofillIntentContract {
    const val MODE_AUTOFILL = "autofill"
    const val MODE_CREDENTIAL_ENTRY = "credential_entry"
    const val MODE_CREDENTIAL_AUTH = "credential_auth"
    const val MODE_PASSKEY_ASSERT = "passkey_assert"
    const val MODE_PASSKEY_CREATE = "passkey_create"
    const val MODE_PASSKEY_AUTH = "passkey_auth"

    const val EXTRA_MODE = "keeva.autofill.mode"
    const val EXTRA_APP_ID = "keeva.autofill.app_id"
    const val EXTRA_WEB_DOMAIN = "keeva.autofill.web_domain"
    const val EXTRA_WEB_SCHEME = "keeva.autofill.web_scheme"
    const val EXTRA_RAW_CALLING_ORIGIN = "keeva.autofill.raw_calling_origin"
    const val EXTRA_FIELD_SET = "keeva.autofill.field_set"
    const val EXTRA_REQUIRE_USERNAME_AND_PASSWORD =
        "keeva.autofill.require_username_and_password"
    const val EXTRA_ENTRY_TOKEN = "keeva.autofill.entry_token"
    const val EXTRA_CONFIRMATION_TOKEN = "keeva.autofill.confirmation_token"
    const val EXTRA_TARGET_LABEL = "keeva.autofill.target_label"
    const val EXTRA_USERNAME_ID = "keeva.autofill.username_id"
    const val EXTRA_PASSWORD_ID = "keeva.autofill.password_id"
    const val EXTRA_OTP_ID = "keeva.autofill.otp_id"
    const val EXTRA_PASSKEY_REQUEST_JSON = "keeva.passkey.request_json"
    const val EXTRA_PASSKEY_CLIENT_DATA_HASH_B64 = "keeva.passkey.client_data_hash_b64"
    const val EXTRA_PASSKEY_APK_CERT_SHA256_B64 = "keeva.passkey.apk_cert_sha256_b64"
    const val EXTRA_PASSKEY_RP_ID = "keeva.passkey.rp_id"
    const val EXTRA_PASSKEY_USERNAME = "keeva.passkey.username"

    internal sealed interface ConfirmationTokenValidation {
        data object Omit : ConfirmationTokenValidation
        data object Reject : ConfirmationTokenValidation
        data class Include(val token: String) : ConfirmationTokenValidation
    }

    internal fun validateConfirmationToken(confirmationToken: String?): ConfirmationTokenValidation =
        when {
            confirmationToken == null -> ConfirmationTokenValidation.Omit
            confirmationToken.isEmpty() -> ConfirmationTokenValidation.Reject
            else -> ConfirmationTokenValidation.Include(confirmationToken)
        }

    fun buildPendingMap(
        mode: String,
        appId: String?,
        webDomain: String?,
        webScheme: String?,
        rawCallingOrigin: String?,
        fieldSet: String,
        requireUsernameAndPassword: Boolean,
        entryToken: String?,
        targetLabel: String?,
        requestJson: String? = null,
        clientDataHashB64: String? = null,
        apkCertSha256B64: String? = null,
        rpId: String? = null,
        username: String? = null,
    ): Map<String, Any?> = buildMap {
        put("mode", mode)
        put("appId", appId)
        put("webDomain", webDomain)
        put("webScheme", webScheme)
        put("rawCallingOrigin", rawCallingOrigin)
        put("fieldSet", fieldSet)
        put("requireUsernameAndPassword", requireUsernameAndPassword)
        put("pendingEntryToken", entryToken)
        put("targetLabel", targetLabel)
        if (requestJson != null) put("requestJson", requestJson)
        if (clientDataHashB64 != null) put("clientDataHashB64", clientDataHashB64)
        if (apkCertSha256B64 != null) put("apkCertSha256B64", apkCertSha256B64)
        if (rpId != null) put("rpId", rpId)
        if (username != null) put("username", username)
    }

    fun toPendingMap(intent: Intent): Map<String, Any?>? {
        val mode = intent.getStringExtra(EXTRA_MODE)
        if (mode.isNullOrEmpty()) return null
        var requestJson = intent.getStringExtra(EXTRA_PASSKEY_REQUEST_JSON)
        var clientDataHashB64 = intent.getStringExtra(EXTRA_PASSKEY_CLIENT_DATA_HASH_B64)
        var apkCertSha256B64 = intent.getStringExtra(EXTRA_PASSKEY_APK_CERT_SHA256_B64)
        var appId = intent.getStringExtra(EXTRA_APP_ID)
        var rawCallingOrigin = intent.getStringExtra(EXTRA_RAW_CALLING_ORIGIN)
        if (mode == MODE_PASSKEY_ASSERT && requestJson.isNullOrEmpty()) {
            val providerReq = runCatching {
                PendingIntentHandler.retrieveProviderGetCredentialRequest(intent)
            }.getOrNull()
            val opt = providerReq?.credentialOptions
                ?.filterIsInstance<GetPublicKeyCredentialOption>()
                ?.firstOrNull()
            if (opt != null) {
                requestJson = opt.requestJson
                if (clientDataHashB64.isNullOrEmpty()) {
                    clientDataHashB64 = PasskeyProtocol.encodeBytesB64Url(opt.clientDataHash)
                }
            }
            if (appId.isNullOrEmpty()) {
                appId = providerReq?.callingAppInfo?.packageName
            }
            if (apkCertSha256B64.isNullOrEmpty() && rawCallingOrigin.isNullOrEmpty()) {
                apkCertSha256B64 = PasskeyProtocol.extractApkSigningCertSha256B64(
                    providerReq?.callingAppInfo?.signingInfo,
                )
            }
        } else if (mode == MODE_PASSKEY_AUTH && requestJson.isNullOrEmpty()) {
            val beginReq = runCatching {
                PendingIntentHandler.retrieveBeginGetCredentialRequest(intent)
            }.getOrNull()
            val opt = beginReq?.beginGetCredentialOptions
                ?.filterIsInstance<BeginGetPublicKeyCredentialOption>()
                ?.firstOrNull()
            if (opt != null) {
                requestJson = opt.requestJson
                if (clientDataHashB64.isNullOrEmpty()) {
                    clientDataHashB64 = PasskeyProtocol.encodeBytesB64Url(opt.clientDataHash)
                }
            }
            if (appId.isNullOrEmpty()) {
                appId = beginReq?.callingAppInfo?.packageName
            }
            if (apkCertSha256B64.isNullOrEmpty() && rawCallingOrigin.isNullOrEmpty()) {
                apkCertSha256B64 = PasskeyProtocol.extractApkSigningCertSha256B64(
                    beginReq?.callingAppInfo?.signingInfo,
                )
            }
        } else if (mode == MODE_PASSKEY_CREATE && requestJson.isNullOrEmpty()) {
            val createReq = runCatching {
                PendingIntentHandler.retrieveProviderCreateCredentialRequest(intent)
            }.getOrNull()
            val pkReq = createReq?.callingRequest as? CreatePublicKeyCredentialRequest
            if (pkReq != null) {
                requestJson = pkReq.requestJson
                if (clientDataHashB64.isNullOrEmpty()) {
                    clientDataHashB64 = PasskeyProtocol.encodeBytesB64Url(pkReq.clientDataHash)
                }
            }
            if (appId.isNullOrEmpty()) {
                appId = createReq?.callingAppInfo?.packageName
            }
            if (apkCertSha256B64.isNullOrEmpty() && rawCallingOrigin.isNullOrEmpty()) {
                apkCertSha256B64 = PasskeyProtocol.extractApkSigningCertSha256B64(
                    createReq?.callingAppInfo?.signingInfo,
                )
            }
        }
        return buildPendingMap(
            mode = mode,
            appId = appId,
            webDomain = intent.getStringExtra(EXTRA_WEB_DOMAIN),
            webScheme = intent.getStringExtra(EXTRA_WEB_SCHEME),
            rawCallingOrigin = rawCallingOrigin,
            fieldSet = intent.getStringExtra(EXTRA_FIELD_SET)
                ?: SystemFillFieldSet.USERNAME_PASSWORD.wire,
            requireUsernameAndPassword = intent.getBooleanExtra(
                EXTRA_REQUIRE_USERNAME_AND_PASSWORD,
                false,
            ),
            entryToken = intent.getStringExtra(EXTRA_ENTRY_TOKEN),
            targetLabel = intent.getStringExtra(EXTRA_TARGET_LABEL),
            requestJson = requestJson,
            clientDataHashB64 = clientDataHashB64,
            apkCertSha256B64 = apkCertSha256B64,
            rpId = intent.getStringExtra(EXTRA_PASSKEY_RP_ID),
            username = intent.getStringExtra(EXTRA_PASSKEY_USERNAME),
        )
    }

    fun buildPasskeyAssertResult(authenticationResponseJson: String): Intent? {
        if (authenticationResponseJson.isEmpty()) return null
        val result = Intent()
        PendingIntentHandler.setGetCredentialResponse(
            result,
            GetCredentialResponse(PublicKeyCredential(authenticationResponseJson)),
        )
        return result
    }

    fun buildPasskeyCreateResult(registrationResponseJson: String): Intent? {
        if (registrationResponseJson.isEmpty()) return null
        val result = Intent()
        PendingIntentHandler.setCreateCredentialResponse(
            result,
            CreatePublicKeyCredentialResponse(registrationResponseJson),
        )
        return result
    }

    fun buildPasskeyAuthResult(
        activity: Activity,
        sourceIntent: Intent,
        entryToken: String,
        title: String,
        username: String,
        confirmationToken: String?,
    ): Intent? {
        val tokenDecision = validateConfirmationToken(confirmationToken)
        if (tokenDecision is ConfirmationTokenValidation.Reject) return null
        val beginRequest = PendingIntentHandler.retrieveBeginGetCredentialRequest(sourceIntent)
            ?: return null
        val pkOption = beginRequest.beginGetCredentialOptions
            .filterIsInstance<BeginGetPublicKeyCredentialOption>()
            .firstOrNull()
            ?: return null
        val requestCode = FillPendingIntentAllocator.nextRequestCode()
        val spec = FillIntentSpec(
            targetActivity = AutofillFastPathActivity::class.java,
            requestCode = requestCode,
            flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
            action = FillPendingIntentAllocator.intentAction(requestCode),
            identifier = FillPendingIntentAllocator.intentIdentifier(requestCode),
            mode = MODE_PASSKEY_ASSERT,
            appId = sourceIntent.getStringExtra(EXTRA_APP_ID),
            rawCallingOrigin = sourceIntent.getStringExtra(EXTRA_RAW_CALLING_ORIGIN),
            fieldSet = sourceIntent.getStringExtra(EXTRA_FIELD_SET)
                ?: SystemFillFieldSet.USERNAME_PASSWORD.wire,
            requireUsernameAndPassword = false,
            targetLabel = sourceIntent.getStringExtra(EXTRA_TARGET_LABEL),
            entryToken = entryToken,
            confirmationToken = (tokenDecision as? ConfirmationTokenValidation.Include)?.token,
            passkeyRequestJson = sourceIntent.getStringExtra(EXTRA_PASSKEY_REQUEST_JSON),
            passkeyClientDataHashB64 = sourceIntent.getStringExtra(EXTRA_PASSKEY_CLIENT_DATA_HASH_B64),
            passkeyApkCertSha256B64 = sourceIntent.getStringExtra(EXTRA_PASSKEY_APK_CERT_SHA256_B64),
            passkeyRpId = sourceIntent.getStringExtra(EXTRA_PASSKEY_RP_ID),
            passkeyUsername = username,
        )
        val entryUsername = username.ifEmpty {
            title.ifEmpty { activity.getString(R.string.credential_entry_fallback_title) }
        }
        val displayName = title.takeIf { it.isNotEmpty() && it != entryUsername }
        val pending = PendingIntent.getActivity(
            activity,
            spec.requestCode,
            spec.toIntent(activity),
            spec.flags,
        )
        val entryBuilder = PublicKeyCredentialEntry.Builder(
            activity,
            entryUsername,
            pending,
            pkOption,
        )
        if (!displayName.isNullOrEmpty()) {
            entryBuilder.setDisplayName(displayName)
        }
        val result = Intent()
        PendingIntentHandler.setBeginGetCredentialResponse(
            result,
            BeginGetCredentialResponse.Builder()
                .addCredentialEntry(entryBuilder.build())
                .build(),
        )
        return result
    }

    fun buildSuccessResultIntent(
        sourceIntent: Intent,
        username: String?,
        password: String?,
        totp: String?,
    ): Intent? {
        return when (sourceIntent.getStringExtra(EXTRA_MODE)) {
            MODE_AUTOFILL -> buildAutofillDatasetResult(
                sourceIntent = sourceIntent,
                username = username,
                password = password,
                totp = totp,
            )
            MODE_CREDENTIAL_ENTRY -> buildCredentialEntryResult(
                username = username,
                password = password,
            )
            else -> null
        }
    }

    internal fun getAutofillIdExtra(intent: Intent, name: String): AutofillId? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Api33AutofillIntentCompat.getAutofillIdExtra(intent, name)
        } else {
            @Suppress("DEPRECATION")
            (intent.getParcelableExtra<Parcelable>(name) as? AutofillId)
        }

    internal fun applyAutofillFieldValue(
        builder: Dataset.Builder,
        id: AutofillId,
        value: AutofillValue,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Api33AutofillIntentCompat.setFieldValue(builder, id, value)
        } else {
            @Suppress("DEPRECATION")
            builder.setValue(id, value)
        }
    }

    private fun buildAutofillDatasetResult(
        sourceIntent: Intent,
        username: String?,
        password: String?,
        totp: String?,
    ): Intent? {
        val usernameId = getAutofillIdExtra(sourceIntent, EXTRA_USERNAME_ID)
        val passwordId = getAutofillIdExtra(sourceIntent, EXTRA_PASSWORD_ID)
        val otpId = getAutofillIdExtra(sourceIntent, EXTRA_OTP_ID)
        val builder = Dataset.Builder()
        var wrote = false
        if (usernameId != null && !username.isNullOrEmpty()) {
            applyAutofillFieldValue(builder, usernameId, AutofillValue.forText(username))
            wrote = true
        }
        if (passwordId != null && !password.isNullOrEmpty()) {
            applyAutofillFieldValue(builder, passwordId, AutofillValue.forText(password))
            wrote = true
        }
        if (otpId != null && !totp.isNullOrEmpty()) {
            applyAutofillFieldValue(builder, otpId, AutofillValue.forText(totp))
            wrote = true
        }
        if (!wrote) return null
        return Intent().putExtra(AutofillManager.EXTRA_AUTHENTICATION_RESULT, builder.build())
    }

    private fun buildCredentialEntryResult(
        username: String?,
        password: String?,
    ): Intent? {
        val user = username ?: return null
        val pass = password ?: return null
        if (user.isEmpty() || pass.isEmpty()) return null
        val result = Intent()
        PendingIntentHandler.setGetCredentialResponse(
            result,
            GetCredentialResponse(PasswordCredential(user, pass)),
        )
        return result
    }

    fun buildCredentialAuthResult(
        activity: Activity,
        sourceIntent: Intent,
        entryToken: String,
        title: String,
        username: String,
        confirmationToken: String?,
    ): Intent? {
        val beginRequest = PendingIntentHandler.retrieveBeginGetCredentialRequest(sourceIntent)
            ?: return null
        val passwordOption = beginRequest.beginGetCredentialOptions
            .filterIsInstance<BeginGetPasswordOption>()
            .firstOrNull()
            ?: return null
        val host = object : CredentialAuthHost {
            override fun hasPasswordOption(): Boolean = true

            override fun readSourceContext(): CredentialAuthSourceContext = CredentialAuthSourceContext(
                appId = sourceIntent.getStringExtra(EXTRA_APP_ID),
                rawCallingOrigin = sourceIntent.getStringExtra(EXTRA_RAW_CALLING_ORIGIN),
                fieldSet = sourceIntent.getStringExtra(EXTRA_FIELD_SET)
                    ?: SystemFillFieldSet.USERNAME_PASSWORD.wire,
                requireUsernameAndPassword = sourceIntent.getBooleanExtra(
                    EXTRA_REQUIRE_USERNAME_AND_PASSWORD,
                    true,
                ),
                targetLabel = sourceIntent.getStringExtra(EXTRA_TARGET_LABEL),
            )

            override fun fallbackTitle(): String =
                activity.getString(R.string.credential_entry_fallback_title)

            override fun createCredentialAuthResult(
                spec: FillIntentSpec,
                entryTitle: String,
                displayName: String?,
            ): Intent? {
                val entryIntent = spec.toIntent(activity)
                val pending = PendingIntent.getActivity(
                    activity,
                    spec.requestCode,
                    entryIntent,
                    spec.flags,
                )
                val entryBuilder = PasswordCredentialEntry.Builder(
                    activity,
                    entryTitle,
                    pending,
                    passwordOption,
                )
                if (!displayName.isNullOrEmpty()) {
                    entryBuilder.setDisplayName(displayName)
                }
                val result = Intent()
                PendingIntentHandler.setBeginGetCredentialResponse(
                    result,
                    BeginGetCredentialResponse.Builder()
                        .addCredentialEntry(entryBuilder.build())
                        .build(),
                )
                return result
            }
        }
        return buildCredentialAuthResultWith(
            host = host,
            entryToken = entryToken,
            title = title,
            username = username,
            confirmationToken = confirmationToken,
        )
    }

    internal fun buildCredentialAuthResultWith(
        host: CredentialAuthHost,
        entryToken: String,
        title: String,
        username: String,
        confirmationToken: String?,
    ): Intent? {
        val tokenDecision = validateConfirmationToken(confirmationToken)
        if (tokenDecision is ConfirmationTokenValidation.Reject) return null
        if (!host.hasPasswordOption()) return null

        val sourceContext = host.readSourceContext()
        val requestCode = FillPendingIntentAllocator.nextRequestCode()
        val spec = FillIntentSpec(
            targetActivity = AutofillFastPathActivity::class.java,
            requestCode = requestCode,
            flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
            action = FillPendingIntentAllocator.intentAction(requestCode),
            identifier = FillPendingIntentAllocator.intentIdentifier(requestCode),
            mode = MODE_CREDENTIAL_ENTRY,
            appId = sourceContext.appId,
            rawCallingOrigin = sourceContext.rawCallingOrigin,
            fieldSet = sourceContext.fieldSet,
            requireUsernameAndPassword = sourceContext.requireUsernameAndPassword,
            targetLabel = sourceContext.targetLabel,
            entryToken = entryToken,
            confirmationToken = (tokenDecision as? ConfirmationTokenValidation.Include)?.token,
        )
        val entryTitle = title.ifEmpty { username.ifEmpty { host.fallbackTitle() } }
        val displayName = if (title.isNotEmpty() && username.isNotEmpty()) username else null
        return host.createCredentialAuthResult(
            spec = spec,
            entryTitle = entryTitle,
            displayName = displayName,
        )
    }
}
