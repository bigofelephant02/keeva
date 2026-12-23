package tech.taicheng.keeva

import android.app.PendingIntent
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import androidx.annotation.RequiresApi
import androidx.credentials.exceptions.ClearCredentialException
import androidx.credentials.exceptions.CreateCredentialException
import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.provider.AuthenticationAction
import androidx.credentials.provider.BeginCreateCredentialRequest
import androidx.credentials.provider.BeginCreateCredentialResponse
import androidx.credentials.provider.BeginCreatePublicKeyCredentialRequest
import androidx.credentials.provider.BeginGetCredentialRequest
import androidx.credentials.provider.BeginGetCredentialResponse
import androidx.credentials.provider.BeginGetPasswordOption
import androidx.credentials.provider.BeginGetPublicKeyCredentialOption
import androidx.credentials.provider.CallingAppInfo
import androidx.credentials.provider.CreateEntry
import androidx.credentials.provider.CredentialProviderService
import androidx.credentials.provider.PasswordCredentialEntry
import androidx.credentials.provider.ProviderClearCredentialStateRequest
import androidx.credentials.provider.PublicKeyCredentialEntry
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

    fun addPasskeyEntry(
        username: String,
        displayName: String?,
        intentSpec: FillIntentSpec,
    )
}

internal interface CreateCredentialResponseSink {
    fun string(resId: Int): String
    fun addCreateEntry(
        accountName: String,
        description: String?,
        intentSpec: FillIntentSpec,
    )
}

@RequiresApi(34)
class KeevaCredentialProviderService : CredentialProviderService() {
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
        val passkeyOption = request.beginGetCredentialOptions
            .filterIsInstance<BeginGetPublicKeyCredentialOption>()
            .firstOrNull()
        if (cancellationSignal.isCanceled || (passwordOption == null && passkeyOption == null)) {
            completeEmptyOnMain()
            return
        }

        val callingAppInfo = request.callingAppInfo
        val appId = callingAppInfo?.packageName?.trim()?.takeIf { it.isNotEmpty() }
        val apkCertSha256B64 = PasskeyProtocol.extractApkSigningCertSha256B64(callingAppInfo?.signingInfo)
        val passkeyClientDataHashB64 = PasskeyProtocol.encodeBytesB64Url(passkeyOption?.clientDataHash)
        executeBeginGetCredentialAsync(
            queryExecutor = SystemAutofillNative.queryExecutor,
            mainPoster = mainPoster,
            prepareBackend = {
                SystemAutofillNative.ensureLoaded(applicationContext)
                AndroidPlatformHost.wakeNow()
            },
            backend = SystemAutofillNative,
            passkeyBackend = if (passkeyOption != null) SystemAutofillNative else null,
            hasPasswordOption = passwordOption != null,
            passkeyRequestJson = passkeyOption?.requestJson,
            passkeyClientDataHashB64 = passkeyClientDataHashB64,
            apkCertSha256B64 = apkCertSha256B64,
            appId = appId,
            originResolver = { allowlistJson -> extractVerifiedOrigin(callingAppInfo, allowlistJson) },
            nowMsProvider = { System.currentTimeMillis() },
            isCancelled = { cancellationSignal.isCanceled || completed.get() },
            buildResponse = { rawOrigin, queryResult, passkeyResult ->
                val builder = BeginGetCredentialResponse.Builder()
                val sink = androidCredentialSink(builder, passwordOption, passkeyOption)
                if (queryResult != null) {
                    buildBeginGetCredentialResponse(
                        appId = appId,
                        rawCallingOrigin = rawOrigin,
                        result = queryResult,
                        sink = sink,
                    )
                }
                if (passkeyResult != null && passkeyOption != null) {
                    buildBeginGetPasskeyResponse(
                        appId = appId,
                        rawCallingOrigin = rawOrigin,
                        apkCertSha256B64 = apkCertSha256B64,
                        requestJson = passkeyOption.requestJson,
                        clientDataHashB64 = passkeyClientDataHashB64,
                        emitLockedAction = queryResult !is SystemFillQueryResponse.Locked,
                        result = passkeyResult,
                        sink = sink,
                    )
                }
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
    ) = executeBeginGetCredentialAsync(
        queryExecutor = queryExecutor,
        mainPoster = mainPoster,
        prepareBackend = prepareBackend,
        backend = backend,
        passkeyBackend = null,
        hasPasswordOption = true,
        passkeyRequestJson = null,
        passkeyClientDataHashB64 = null,
        apkCertSha256B64 = null,
        appId = appId,
        originResolver = originResolver,
        nowMsProvider = nowMsProvider,
        isCancelled = isCancelled,
        buildResponse = { rawOrigin, queryResult, _ ->
            buildResponse(rawOrigin, queryResult ?: SystemFillQueryResponse.InvalidRequest)
        },
        deliver = deliver,
    )

    internal fun <R> executeBeginGetCredentialAsync(
        queryExecutor: Executor,
        mainPoster: (Runnable) -> Unit,
        prepareBackend: () -> Unit,
        backend: SystemAutofillBackend,
        passkeyBackend: PasskeyBackend?,
        hasPasswordOption: Boolean,
        passkeyRequestJson: String?,
        passkeyClientDataHashB64: String?,
        apkCertSha256B64: String?,
        appId: String?,
        originResolver: (String) -> String?,
        nowMsProvider: () -> Long,
        isCancelled: () -> Boolean,
        buildResponse: (String?, SystemFillQueryResponse?, PasskeyQueryAssertResponse?) -> R,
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
                val nowMs = nowMsProvider()
                val result = if (hasPasswordOption) {
                    val query = buildCredentialQueryRequest(
                        appId = appId,
                        rawCallingOrigin = rawCallingOrigin,
                    )
                    backend.query(query, nowMs)
                } else {
                    null
                }
                val passkeyResult = if (passkeyBackend != null && passkeyRequestJson != null) {
                    val pkReq = PasskeyBridgeRequest(
                        requestJson = passkeyRequestJson,
                        clientDataHashB64 = passkeyClientDataHashB64,
                        appId = appId,
                        rawVerifiedOrigin = rawCallingOrigin,
                        apkCertSha256B64 = if (rawCallingOrigin == null) apkCertSha256B64 else null,
                    )
                    passkeyBackend.passkeyQueryAssert(pkReq, nowMs)
                } else {
                    null
                }
                if (isCancelled()) {
                    postEmpty()
                    return@execute
                }
                mainPoster {
                    if (isCancelled()) {
                        deliver(null)
                    } else {
                        deliver(buildResponse(rawCallingOrigin, result, passkeyResult))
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

    internal fun processBeginGetPasskeyWithBackend(
        allowlistBackend: SystemAutofillBackend,
        passkeyBackend: PasskeyBackend,
        requestJson: String,
        clientDataHashB64: String?,
        appId: String?,
        originResolver: (String) -> String?,
        apkCertSha256B64: String?,
        nowMs: Long,
        isCancelled: () -> Boolean = { false },
        sink: CredentialResponseSink,
    ): Boolean {
        val allowlistJson = allowlistBackend.privilegedBrowserAllowlist()
        val rawCallingOrigin = originResolver(allowlistJson)
        val result = passkeyBackend.passkeyQueryAssert(
            PasskeyBridgeRequest(
                requestJson = requestJson,
                clientDataHashB64 = clientDataHashB64,
                appId = appId,
                rawVerifiedOrigin = rawCallingOrigin,
                apkCertSha256B64 = if (rawCallingOrigin == null) apkCertSha256B64 else null,
            ),
            nowMs,
        )
        if (isCancelled()) return false
        buildBeginGetPasskeyResponse(
            appId = appId,
            rawCallingOrigin = rawCallingOrigin,
            apkCertSha256B64 = if (rawCallingOrigin == null) apkCertSha256B64 else null,
            requestJson = requestJson,
            clientDataHashB64 = clientDataHashB64,
            emitLockedAction = true,
            result = result,
            sink = sink,
        )
        return true
    }

    internal fun processBeginCreatePasskeyWithBackend(
        allowlistBackend: SystemAutofillBackend,
        passkeyBackend: PasskeyBackend,
        requestJson: String,
        clientDataHashB64: String?,
        appId: String?,
        originResolver: (String) -> String?,
        apkCertSha256B64: String?,
        nowMs: Long,
        sink: CreateCredentialResponseSink,
    ): CreateCredentialException? {
        val allowlistJson = allowlistBackend.privilegedBrowserAllowlist()
        val rawCallingOrigin = originResolver(allowlistJson)
        val effectiveCert = if (rawCallingOrigin == null) apkCertSha256B64 else null
        val status = passkeyBackend.passkeyBeginCreateStatus(
            PasskeyBridgeRequest(
                requestJson = requestJson,
                clientDataHashB64 = clientDataHashB64,
                appId = appId,
                rawVerifiedOrigin = rawCallingOrigin,
                apkCertSha256B64 = effectiveCert,
            ),
            nowMs,
        )
        return when (status) {
            is PasskeyBeginCreateResponse.Locked -> {
                val requestCode = nextRequestCode()
                sink.addCreateEntry(
                    accountName = sink.string(R.string.credential_create_passkey_account),
                    description = sink.string(R.string.credential_create_passkey_locked),
                    intentSpec = FillIntentSpec(
                        targetActivity = AutofillActivity::class.java,
                        requestCode = requestCode,
                        flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
                        action = FillPendingIntentAllocator.intentAction(requestCode),
                        identifier = FillPendingIntentAllocator.intentIdentifier(requestCode),
                        mode = AutofillIntentContract.MODE_PASSKEY_CREATE,
                        appId = appId,
                        rawCallingOrigin = rawCallingOrigin,
                        targetLabel = status.rpId,
                        passkeyRequestJson = requestJson,
                        passkeyClientDataHashB64 = clientDataHashB64,
                        passkeyApkCertSha256B64 = effectiveCert,
                        passkeyRpId = status.rpId,
                        passkeyUsername = status.username,
                    ),
                )
                null
            }
            is PasskeyBeginCreateResponse.Ready -> {
                val requestCode = nextRequestCode()
                sink.addCreateEntry(
                    accountName = status.username.ifEmpty {
                        sink.string(R.string.credential_create_passkey_account)
                    },
                    description = sink.string(R.string.credential_create_passkey_description),
                    intentSpec = FillIntentSpec(
                        targetActivity = AutofillActivity::class.java,
                        requestCode = requestCode,
                        flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
                        action = FillPendingIntentAllocator.intentAction(requestCode),
                        identifier = FillPendingIntentAllocator.intentIdentifier(requestCode),
                        mode = AutofillIntentContract.MODE_PASSKEY_CREATE,
                        appId = appId,
                        rawCallingOrigin = rawCallingOrigin,
                        targetLabel = status.rpId,
                        passkeyRequestJson = requestJson,
                        passkeyClientDataHashB64 = clientDataHashB64,
                        passkeyApkCertSha256B64 = effectiveCert,
                        passkeyRpId = status.rpId,
                        passkeyUsername = status.username,
                    ),
                )
                null
            }
            is PasskeyBeginCreateResponse.Blocked -> PasskeyProtocol.mapBeginCreateException(
                code = status.reason,
                isBlockReason = true,
                string = sink::string,
            )
            is PasskeyBeginCreateResponse.Error -> PasskeyProtocol.mapBeginCreateException(
                code = status.error,
                isBlockReason = false,
                string = sink::string,
            )
        }
    }

    private fun androidCredentialSink(
        responseBuilder: BeginGetCredentialResponse.Builder,
        passwordOption: BeginGetPasswordOption?,
        passkeyOption: BeginGetPublicKeyCredentialOption?,
    ): CredentialResponseSink = object : CredentialResponseSink {
        override fun string(resId: Int): String = getString(resId)

        override fun addAuthenticationAction(title: String, intentSpec: FillIntentSpec) {
            val pending = PendingIntent.getActivity(
                this@KeevaCredentialProviderService,
                intentSpec.requestCode,
                intentSpec.toIntent(this@KeevaCredentialProviderService),
                intentSpec.flags,
            )
            responseBuilder.addAuthenticationAction(AuthenticationAction(title, pending))
        }

        override fun addPasswordEntry(
            title: String,
            displayName: String?,
            intentSpec: FillIntentSpec,
        ) {
            val option = passwordOption ?: return
            val pending = PendingIntent.getActivity(
                this@KeevaCredentialProviderService,
                intentSpec.requestCode,
                intentSpec.toIntent(this@KeevaCredentialProviderService),
                intentSpec.flags,
            )
            val entryBuilder = PasswordCredentialEntry.Builder(
                this@KeevaCredentialProviderService,
                title,
                pending,
                option,
            )
            if (!displayName.isNullOrEmpty()) {
                entryBuilder.setDisplayName(displayName)
            }
            responseBuilder.addCredentialEntry(entryBuilder.build())
        }

        override fun addPasskeyEntry(
            username: String,
            displayName: String?,
            intentSpec: FillIntentSpec,
        ) {
            val option = passkeyOption ?: return
            val pending = PendingIntent.getActivity(
                this@KeevaCredentialProviderService,
                intentSpec.requestCode,
                intentSpec.toIntent(this@KeevaCredentialProviderService),
                intentSpec.flags,
            )
            val entryBuilder = PublicKeyCredentialEntry.Builder(
                this@KeevaCredentialProviderService,
                username,
                pending,
                option,
            )
            if (!displayName.isNullOrEmpty()) {
                entryBuilder.setDisplayName(displayName)
            }
            responseBuilder.addCredentialEntry(entryBuilder.build())
        }
    }

    private fun buildBeginGetPasskeyResponse(
        appId: String?,
        rawCallingOrigin: String?,
        apkCertSha256B64: String?,
        requestJson: String,
        clientDataHashB64: String?,
        emitLockedAction: Boolean,
        result: PasskeyQueryAssertResponse,
        sink: CredentialResponseSink,
    ) {
        when (result) {
            is PasskeyQueryAssertResponse.Locked -> {
                if (emitLockedAction) {
                    val requestCode = nextRequestCode()
                    sink.addAuthenticationAction(
                        title = sink.string(R.string.credential_unlock_action),
                        intentSpec = FillIntentSpec(
                            targetActivity = AutofillActivity::class.java,
                            requestCode = requestCode,
                            flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
                            action = FillPendingIntentAllocator.intentAction(requestCode),
                            identifier = FillPendingIntentAllocator.intentIdentifier(requestCode),
                            mode = AutofillIntentContract.MODE_PASSKEY_AUTH,
                            appId = appId,
                            rawCallingOrigin = rawCallingOrigin,
                            passkeyRequestJson = requestJson,
                            passkeyClientDataHashB64 = clientDataHashB64,
                            passkeyApkCertSha256B64 = apkCertSha256B64,
                        ),
                    )
                }
            }
            is PasskeyQueryAssertResponse.Candidates -> {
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
                        mode = AutofillIntentContract.MODE_PASSKEY_ASSERT,
                        appId = appId,
                        rawCallingOrigin = rawCallingOrigin,
                        targetLabel = result.originLabel,
                        entryToken = item.token,
                        passkeyRequestJson = requestJson,
                        passkeyClientDataHashB64 = clientDataHashB64,
                        passkeyApkCertSha256B64 = apkCertSha256B64,
                        passkeyRpId = item.rpId,
                        passkeyUsername = item.username,
                    )
                    val username = item.username.ifEmpty {
                        item.entryTitle.ifEmpty { fallbackTitle }
                    }
                    val displayName = item.entryTitle.takeIf { it.isNotEmpty() && it != username }
                    sink.addPasskeyEntry(
                        username = username,
                        displayName = displayName,
                        intentSpec = entrySpec,
                    )
                }
            }
            is PasskeyQueryAssertResponse.Error -> Unit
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
        val mainPoster = defaultMainDispatcher()
        val completed = AtomicBoolean(false)
        fun completeErrorOnMain(exception: CreateCredentialException) {
            mainPoster {
                if (completed.compareAndSet(false, true)) {
                    callback.onError(exception)
                }
            }
        }
        cancellationSignal.setOnCancelListener {
            completeErrorOnMain(
                CreateCredentialUnsupportedException(getString(R.string.credential_create_unsupported)),
            )
        }
        val pkRequest = request as? BeginCreatePublicKeyCredentialRequest
        if (pkRequest == null) {
            completeErrorOnMain(
                CreateCredentialUnsupportedException(getString(R.string.credential_create_unsupported)),
            )
            return
        }
        if (cancellationSignal.isCanceled) {
            return
        }
        val callingAppInfo = pkRequest.callingAppInfo
        val appId = callingAppInfo?.packageName?.trim()?.takeIf { it.isNotEmpty() }
        val apkCertSha256B64 = PasskeyProtocol.extractApkSigningCertSha256B64(callingAppInfo?.signingInfo)
        val clientDataHashB64 = PasskeyProtocol.encodeBytesB64Url(pkRequest.clientDataHash)
        SystemAutofillNative.queryExecutor.execute {
            if (cancellationSignal.isCanceled || completed.get()) return@execute
            SystemAutofillNative.ensureLoaded(applicationContext)
            AndroidPlatformHost.wakeNow()
            val responseBuilder = BeginCreateCredentialResponse.Builder()
            val error = processBeginCreatePasskeyWithBackend(
                allowlistBackend = SystemAutofillNative,
                passkeyBackend = SystemAutofillNative,
                requestJson = pkRequest.requestJson,
                clientDataHashB64 = clientDataHashB64,
                appId = appId,
                originResolver = { allowlistJson -> extractVerifiedOrigin(callingAppInfo, allowlistJson) },
                apkCertSha256B64 = apkCertSha256B64,
                nowMs = System.currentTimeMillis(),
                sink = object : CreateCredentialResponseSink {
                    override fun string(resId: Int): String = getString(resId)
                    override fun addCreateEntry(
                        accountName: String,
                        description: String?,
                        intentSpec: FillIntentSpec,
                    ) {
                        val pending = PendingIntent.getActivity(
                            this@KeevaCredentialProviderService,
                            intentSpec.requestCode,
                            intentSpec.toIntent(this@KeevaCredentialProviderService),
                            intentSpec.flags,
                        )
                        val builder = CreateEntry.Builder(accountName, pending)
                        if (!description.isNullOrEmpty()) {
                            builder.setDescription(description)
                        }
                        responseBuilder.addCreateEntry(builder.build())
                    }
                },
            )
            mainPoster {
                if (cancellationSignal.isCanceled) return@mainPoster
                if (!completed.compareAndSet(false, true)) return@mainPoster
                if (error != null) {
                    callback.onError(error)
                } else {
                    callback.onResult(responseBuilder.build())
                }
            }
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
                SystemAutofillNative.passkeyClear()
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
        internal fun nextRequestCode(): Int = FillPendingIntentAllocator.nextRequestCode()
    }
}
