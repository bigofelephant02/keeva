package tech.taicheng.keelune

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.service.autofill.Dataset
import android.service.autofill.Field
import android.view.autofill.AutofillId
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import androidx.credentials.GetCredentialResponse
import androidx.credentials.PasswordCredential
import androidx.credentials.provider.BeginGetCredentialResponse
import androidx.credentials.provider.BeginGetPasswordOption
import androidx.credentials.provider.PasswordCredentialEntry
import androidx.credentials.provider.PendingIntentHandler
import java.util.concurrent.atomic.AtomicInteger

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
    private const val ACTION_FILL_PREFIX = "tech.taicheng.keelune.autofill.FILL"
    private const val IDENTIFIER_PREFIX = "keelune-fill"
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

    const val EXTRA_MODE = "keelune.autofill.mode"
    const val EXTRA_APP_ID = "keelune.autofill.app_id"
    const val EXTRA_WEB_DOMAIN = "keelune.autofill.web_domain"
    const val EXTRA_WEB_SCHEME = "keelune.autofill.web_scheme"
    const val EXTRA_RAW_CALLING_ORIGIN = "keelune.autofill.raw_calling_origin"
    const val EXTRA_FIELD_SET = "keelune.autofill.field_set"
    const val EXTRA_REQUIRE_USERNAME_AND_PASSWORD =
        "keelune.autofill.require_username_and_password"
    const val EXTRA_ENTRY_TOKEN = "keelune.autofill.entry_token"
    const val EXTRA_CONFIRMATION_TOKEN = "keelune.autofill.confirmation_token"
    const val EXTRA_TARGET_LABEL = "keelune.autofill.target_label"
    const val EXTRA_USERNAME_ID = "keelune.autofill.username_id"
    const val EXTRA_PASSWORD_ID = "keelune.autofill.password_id"
    const val EXTRA_OTP_ID = "keelune.autofill.otp_id"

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
    ): Map<String, Any?> = mapOf(
        "mode" to mode,
        "appId" to appId,
        "webDomain" to webDomain,
        "webScheme" to webScheme,
        "rawCallingOrigin" to rawCallingOrigin,
        "fieldSet" to fieldSet,
        "requireUsernameAndPassword" to requireUsernameAndPassword,
        "pendingEntryToken" to entryToken,
        "targetLabel" to targetLabel,
    )

    fun toPendingMap(intent: Intent): Map<String, Any?>? {
        val mode = intent.getStringExtra(EXTRA_MODE)
        if (mode.isNullOrEmpty()) return null
        return buildPendingMap(
            mode = mode,
            appId = intent.getStringExtra(EXTRA_APP_ID),
            webDomain = intent.getStringExtra(EXTRA_WEB_DOMAIN),
            webScheme = intent.getStringExtra(EXTRA_WEB_SCHEME),
            rawCallingOrigin = intent.getStringExtra(EXTRA_RAW_CALLING_ORIGIN),
            fieldSet = intent.getStringExtra(EXTRA_FIELD_SET)
                ?: SystemFillFieldSet.USERNAME_PASSWORD.wire,
            requireUsernameAndPassword = intent.getBooleanExtra(
                EXTRA_REQUIRE_USERNAME_AND_PASSWORD,
                false,
            ),
            entryToken = intent.getStringExtra(EXTRA_ENTRY_TOKEN),
            targetLabel = intent.getStringExtra(EXTRA_TARGET_LABEL),
        )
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

    private fun buildAutofillDatasetResult(
        sourceIntent: Intent,
        username: String?,
        password: String?,
        totp: String?,
    ): Intent? {
        val usernameId = sourceIntent.getParcelableExtra(EXTRA_USERNAME_ID, AutofillId::class.java)
        val passwordId = sourceIntent.getParcelableExtra(EXTRA_PASSWORD_ID, AutofillId::class.java)
        val otpId = sourceIntent.getParcelableExtra(EXTRA_OTP_ID, AutofillId::class.java)
        val builder = Dataset.Builder()
        var wrote = false
        if (usernameId != null && !username.isNullOrEmpty()) {
            builder.setField(
                usernameId,
                Field.Builder().setValue(AutofillValue.forText(username)).build(),
            )
            wrote = true
        }
        if (passwordId != null && !password.isNullOrEmpty()) {
            builder.setField(
                passwordId,
                Field.Builder().setValue(AutofillValue.forText(password)).build(),
            )
            wrote = true
        }
        if (otpId != null && !totp.isNullOrEmpty()) {
            builder.setField(
                otpId,
                Field.Builder().setValue(AutofillValue.forText(totp)).build(),
            )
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
