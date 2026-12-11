package tech.taicheng.keelune

import android.app.PendingIntent
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import androidx.credentials.exceptions.ClearCredentialException
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.provider.AuthenticationAction
import androidx.credentials.provider.BeginCreateCredentialRequest
import androidx.credentials.provider.BeginCreateCredentialResponse
import androidx.credentials.provider.BeginGetCredentialRequest
import androidx.credentials.provider.BeginGetCredentialResponse
import androidx.credentials.provider.BeginGetPasswordOption
import androidx.credentials.provider.CallingAppInfo
import androidx.credentials.provider.CredentialProviderService
import androidx.credentials.provider.PasswordCredentialEntry
import androidx.credentials.provider.ProviderClearCredentialStateRequest
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

internal fun buildCredentialQueryRequest(
    appId: String?,
    rawCallingOrigin: String?,
): SystemFillQueryRequest = SystemFillQueryRequest(
    appId = appId,
    rawVerifiedOrigin = rawCallingOrigin,
    webDomain = null,
    webScheme = null,
    fieldSet = SystemFillFieldSet.USERNAME_PASSWORD,
    requireUsernameAndPassword = true,
)

internal interface CredentialResponseSink {
    fun string(resId: Int): String
    fun addAuthenticationAction(title: String, intentSpec: FillIntentSpec)
    fun addPasswordEntry(
        title: String,
        displayName: String?,
        intentSpec: FillIntentSpec,
    )
}

class KeeluneCredentialProviderService : CredentialProviderService() {
    override fun onBeginGetCredentialRequest(
        request: BeginGetCredentialRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<BeginGetCredentialResponse, GetCredentialException>,
    ) {
        val mainPoster = defaultMainDispatcher()
        val completed = AtomicBoolean(false)
        fun completeEmptyOnMain() {
            mainPoster {
                if (completed.compareAndSet(false, true)) {
                    callback.onResult(BeginGetCredentialResponse())
                }
            }
        }
        cancellationSignal.setOnCancelListener { completeEmptyOnMain() }
        val passwordOption = request.beginGetCredentialOptions
            .filterIsInstance<BeginGetPasswordOption>()
            .firstOrNull()
        if (cancellationSignal.isCanceled || passwordOption == null) {
            completeEmptyOnMain()
            return
        }

        val callingAppInfo = request.callingAppInfo
        val appId = callingAppInfo?.packageName?.trim()?.takeIf { it.isNotEmpty() }
        executeBeginGetCredentialAsync(
            queryExecutor = SystemAutofillNative.queryExecutor,
            mainPoster = mainPoster,
            prepareBackend = { SystemAutofillNative.ensureLoaded(applicationContext) },
            backend = SystemAutofillNative,
            appId = appId,
            originResolver = { allowlistJson -> extractVerifiedOrigin(callingAppInfo, allowlistJson) },
            nowMsProvider = { System.currentTimeMillis() },
            isCancelled = { cancellationSignal.isCanceled || completed.get() },
            buildResponse = { rawOrigin, queryResult ->
                val builder = BeginGetCredentialResponse.Builder()
                buildBeginGetCredentialResponse(
                    appId = appId,
                    rawCallingOrigin = rawOrigin,
                    result = queryResult,
                    sink = androidCredentialSink(builder, passwordOption),
                )
                builder.build()
            },
            deliver = { response ->
                if (completed.compareAndSet(false, true)) {
                    callback.onResult(response)
                }
            },
        )
    }

    internal fun <R> executeBeginGetCredentialAsync(
        queryExecutor: Executor,
        mainPoster: (Runnable) -> Unit,
        prepareBackend: () -> Unit,
        backend: SystemAutofillBackend,
        appId: String?,
        originResolver: (String) -> String?,
        nowMsProvider: () -> Long,
        isCancelled: () -> Boolean,
        buildResponse: (String?, SystemFillQueryResponse) -> R,
        deliver: (R?) -> Unit,
    ) {
        fun postEmpty() {
            mainPoster { deliver(null) }
        }
        try {
            queryExecutor.execute {
                if (isCancelled()) {
                    postEmpty()
                    return@execute
                }
                prepareBackend()
                val allowlistJson = backend.privilegedBrowserAllowlist()
                val rawCallingOrigin = originResolver(allowlistJson)
                val query = buildCredentialQueryRequest(
                    appId = appId,
                    rawCallingOrigin = rawCallingOrigin,
                )
                val result = backend.query(query, nowMsProvider())
                if (isCancelled()) {
                    postEmpty()
                    return@execute
                }
                mainPoster {
                    if (isCancelled()) {
                        deliver(null)
                    } else {
                        deliver(buildResponse(rawCallingOrigin, result))
                    }
                }
            }
        } catch (_: RuntimeException) {
            postEmpty()
        }
    }

    internal fun processBeginGetCredentialWithBackend(
        backend: SystemAutofillBackend,
        appId: String?,
        originResolver: (String) -> String?,
        nowMs: Long,
        isCancelled: () -> Boolean = { false },
        sink: CredentialResponseSink,
    ): Boolean {
        val allowlistJson = backend.privilegedBrowserAllowlist()
        val rawCallingOrigin = originResolver(allowlistJson)
        val query = buildCredentialQueryRequest(
            appId = appId,
            rawCallingOrigin = rawCallingOrigin,
        )
        val result = backend.query(query, nowMs)
        if (isCancelled()) return false
        buildBeginGetCredentialResponse(
            appId = appId,
            rawCallingOrigin = rawCallingOrigin,
            result = result,
            sink = sink,
        )
        return true
    }

    private fun androidCredentialSink(
        responseBuilder: BeginGetCredentialResponse.Builder,
        passwordOption: BeginGetPasswordOption,
    ): CredentialResponseSink = object : CredentialResponseSink {
        override fun string(resId: Int): String = getString(resId)

        override fun addAuthenticationAction(title: String, intentSpec: FillIntentSpec) {
            val pending = PendingIntent.getActivity(
                this@KeeluneCredentialProviderService,
                intentSpec.requestCode,
                intentSpec.toIntent(this@KeeluneCredentialProviderService),
                intentSpec.flags,
            )
            responseBuilder.addAuthenticationAction(AuthenticationAction(title, pending))
        }

        override fun addPasswordEntry(
            title: String,
            displayName: String?,
            intentSpec: FillIntentSpec,
        ) {
            val pending = PendingIntent.getActivity(
                this@KeeluneCredentialProviderService,
                intentSpec.requestCode,
                intentSpec.toIntent(this@KeeluneCredentialProviderService),
                intentSpec.flags,
            )
            val entryBuilder = PasswordCredentialEntry.Builder(
                this@KeeluneCredentialProviderService,
                title,
                pending,
                passwordOption,
            )
            if (!displayName.isNullOrEmpty()) {
                entryBuilder.setDisplayName(displayName)
            }
            responseBuilder.addCredentialEntry(entryBuilder.build())
        }
    }

    private fun buildBeginGetCredentialResponse(
        appId: String?,
        rawCallingOrigin: String?,
        result: SystemFillQueryResponse,
        sink: CredentialResponseSink,
    ) {
        when (result) {
            is SystemFillQueryResponse.Locked -> {
                sink.addAuthenticationAction(
                    title = sink.string(R.string.credential_unlock_action),
                    intentSpec = buildPickerIntentSpec(
                        mode = AutofillIntentContract.MODE_CREDENTIAL_AUTH,
                        appId = appId,
                        rawCallingOrigin = rawCallingOrigin,
                        targetLabel = null,
                    ),
                )
            }
            is SystemFillQueryResponse.Candidates -> {
                val fallbackTitle = sink.string(R.string.credential_entry_fallback_title)
                for (item in result.items) {
                    val targetClass = if (item.requiresConfirmation) {
                        AutofillActivity::class.java
                    } else {
                        AutofillFastPathActivity::class.java
                    }
                    val entryRequestCode = nextRequestCode()
                    val entrySpec = FillIntentSpec(
                        targetActivity = targetClass,
                        requestCode = entryRequestCode,
                        flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
                        action = FillPendingIntentAllocator.intentAction(entryRequestCode),
                        identifier = FillPendingIntentAllocator.intentIdentifier(entryRequestCode),
                        mode = AutofillIntentContract.MODE_CREDENTIAL_ENTRY,
                        appId = appId,
                        rawCallingOrigin = rawCallingOrigin,
                        fieldSet = SystemFillFieldSet.USERNAME_PASSWORD.wire,
                        requireUsernameAndPassword = true,
                        targetLabel = result.targetLabel,
                        entryToken = item.entryToken,
                    )
                    val title = item.primaryDisplay?.takeIf { it.isNotEmpty() } ?: fallbackTitle
                    val displayName = item.secondaryDisplay?.takeIf { it.isNotEmpty() }
                    sink.addPasswordEntry(
                        title = title,
                        displayName = displayName,
                        intentSpec = entrySpec,
                    )
                }

                if (result.showAppSearch) {
                    sink.addAuthenticationAction(
                        title = sink.string(R.string.autofill_search_action),
                        intentSpec = buildPickerIntentSpec(
                            mode = AutofillIntentContract.MODE_CREDENTIAL_AUTH,
                            appId = appId,
                            rawCallingOrigin = rawCallingOrigin,
                            targetLabel = result.targetLabel,
                        ),
                    )
                }
            }
            SystemFillQueryResponse.InvalidRequest -> Unit
        }
    }

    override fun onBeginCreateCredentialRequest(
        request: BeginCreateCredentialRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<BeginCreateCredentialResponse, CreateCredentialException>,
    ) {
        defaultMainDispatcher().invoke {
            callback.onError(
                CreateCredentialUnsupportedException(getString(R.string.credential_create_unsupported)),
            )
        }
    }

    override fun onClearCredentialStateRequest(
        request: ProviderClearCredentialStateRequest,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<Void?, ClearCredentialException>,
    ) {
        val mainPoster = defaultMainDispatcher()
        val completed = AtomicBoolean(false)
        fun completeOnMain() {
            mainPoster {
                if (completed.compareAndSet(false, true)) {
                    callback.onResult(null)
                }
            }
        }
        cancellationSignal.setOnCancelListener { completeOnMain() }
        if (cancellationSignal.isCanceled) {
            completeOnMain()
            return
        }
        SystemAutofillNative.queryExecutor.execute {
            if (!cancellationSignal.isCanceled && !completed.get()) {
                SystemAutofillNative.ensureLoaded(applicationContext)
                SystemAutofillNative.clear()
            }
            completeOnMain()
        }
    }

    private fun extractVerifiedOrigin(
        callingAppInfo: CallingAppInfo?,
        allowlistJson: String,
    ): String? {
        if (callingAppInfo == null || !callingAppInfo.isOriginPopulated()) return null
        return try {
            callingAppInfo.getOrigin(allowlistJson)
        } catch (_: IllegalStateException) {
            // Caller not privileged in the Rust release allowlist: leave origin unverified.
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private fun buildPickerIntentSpec(
        mode: String,
        appId: String?,
        rawCallingOrigin: String?,
        targetLabel: String?,
    ): FillIntentSpec {
        val requestCode = nextRequestCode()
        return FillIntentSpec(
            targetActivity = AutofillActivity::class.java,
            requestCode = requestCode,
            flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
            action = FillPendingIntentAllocator.intentAction(requestCode),
            identifier = FillPendingIntentAllocator.intentIdentifier(requestCode),
            mode = mode,
            appId = appId,
            rawCallingOrigin = rawCallingOrigin,
            fieldSet = SystemFillFieldSet.USERNAME_PASSWORD.wire,
            requireUsernameAndPassword = true,
            targetLabel = targetLabel,
        )
    }

    companion object {
        internal val requestCodeSeq: AtomicInteger
            get() = FillPendingIntentAllocator.requestCodeSeq

        internal fun nextRequestCode(): Int = FillPendingIntentAllocator.nextRequestCode()
    }
}
