package tech.taicheng.keeva

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.enableEdgeToEdge
import androidx.credentials.exceptions.CreateCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.provider.PendingIntentHandler
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean

internal class SystemFillCompletionCoordinator(
    private val backend: SystemAutofillBackend,
    private val fillExecutor: Executor,
    private val mainPoster: (Runnable) -> Unit,
    private val prepareBackend: () -> Unit = {},
    private val nowMsProvider: () -> Long = { System.currentTimeMillis() },
) {
    private sealed interface WorkerStep {
        data class Outcome(val map: Map<String, Any?>) : WorkerStep
        data class CredentialAuth(val confirmationToken: String?) : WorkerStep
        data class Released(val payload: SystemFillReleaseResponse.Released) : WorkerStep
    }

    fun completeFill(
        pendingState: AutofillPendingRequestState,
        mode: String?,
        args: Map<*, *>?,
        isActivityGone: () -> Boolean,
        buildCredentialAuthIntent: (entryToken: String, title: String, username: String, confirmationToken: String?) -> Intent?,
        buildReleaseIntent: (SystemFillReleaseResponse.Released) -> Intent?,
        applyOsResult: (Intent) -> Unit,
        finishActivity: () -> Unit,
        onOutcome: (Map<String, Any?>?) -> Unit,
    ) {
        val attemptEpoch = pendingState.beginCompleteAttempt()
        if (attemptEpoch == null) {
            onOutcome(null)
            return
        }
        val entryToken = args?.get("entryToken") as? String
        if (entryToken.isNullOrEmpty()) {
            pendingState.finishCompleteAttempt(attemptEpoch, canSettle = false)
            pendingState.markNonReusable()
            onOutcome(null)
            return
        }
        val confirmed = args["confirmed"] as? Boolean ?: false
        val title = args["title"] as? String ?: ""
        val username = args["username"] as? String ?: ""
        val isCredentialAuth = mode == AutofillIntentContract.MODE_CREDENTIAL_AUTH

        try {
            fillExecutor.execute {
                val step = try {
                    prepareBackend()
                    runJniStep(
                        isCredentialAuth = isCredentialAuth,
                        entryToken = entryToken,
                        confirmed = confirmed,
                        nowMs = nowMsProvider(),
                    )
                } catch (_: Throwable) {
                    null
                }
                mainPoster {
                    if (isActivityGone() || !pendingState.finishCompleteAttempt(attemptEpoch, canSettle = step != null)) {
                        if (step == null && !isActivityGone()) {
                            pendingState.markNonReusable()
                        }
                        onOutcome(null)
                        return@mainPoster
                    }
                    settleOnMain(
                        pendingState = pendingState,
                        step = requireNotNull(step),
                        entryToken = entryToken,
                        title = title,
                        username = username,
                        buildCredentialAuthIntent = buildCredentialAuthIntent,
                        buildReleaseIntent = buildReleaseIntent,
                        applyOsResult = applyOsResult,
                        finishActivity = finishActivity,
                        onOutcome = onOutcome,
                    )
                }
            }
        } catch (_: Throwable) {
            pendingState.finishCompleteAttempt(attemptEpoch, canSettle = false)
            pendingState.markNonReusable()
            onOutcome(null)
        }
    }

    private fun runJniStep(
        isCredentialAuth: Boolean,
        entryToken: String,
        confirmed: Boolean,
        nowMs: Long,
    ): WorkerStep {
        val confirmationToken = if (confirmed) {
            when (val confirm = backend.confirm(entryToken, nowMs)) {
                is SystemFillConfirmResponse.Confirmed -> confirm.confirmationToken
                else -> return WorkerStep.Outcome(SystemFillOutcome.fromConfirm(confirm))
            }
        } else {
            null
        }
        if (isCredentialAuth) {
            return WorkerStep.CredentialAuth(confirmationToken)
        }
        return when (val release = backend.release(entryToken, confirmationToken, nowMs)) {
            is SystemFillReleaseResponse.Released -> WorkerStep.Released(release)
            else -> WorkerStep.Outcome(SystemFillOutcome.fromRelease(release))
        }
    }

    private fun settleOnMain(
        pendingState: AutofillPendingRequestState,
        step: WorkerStep,
        entryToken: String,
        title: String,
        username: String,
        buildCredentialAuthIntent: (String, String, String, String?) -> Intent?,
        buildReleaseIntent: (SystemFillReleaseResponse.Released) -> Intent?,
        applyOsResult: (Intent) -> Unit,
        finishActivity: () -> Unit,
        onOutcome: (Map<String, Any?>?) -> Unit,
    ) {
        when (step) {
            is WorkerStep.Outcome -> {
                pendingState.markNonReusable()
                onOutcome(step.map)
            }
            is WorkerStep.CredentialAuth -> {
                val resultIntent = buildCredentialAuthIntent(
                    entryToken,
                    title,
                    username,
                    step.confirmationToken,
                )
                completeWithIntent(pendingState, resultIntent, applyOsResult, finishActivity, onOutcome)
            }
            is WorkerStep.Released -> {
                val resultIntent = buildReleaseIntent(step.payload)
                completeWithIntent(pendingState, resultIntent, applyOsResult, finishActivity, onOutcome)
            }
        }
    }

    private fun completeWithIntent(
        pendingState: AutofillPendingRequestState,
        resultIntent: Intent?,
        applyOsResult: (Intent) -> Unit,
        finishActivity: () -> Unit,
        onOutcome: (Map<String, Any?>?) -> Unit,
    ) {
        if (resultIntent == null) {
            pendingState.markNonReusable()
            onOutcome(SystemFillOutcome.fromRelease(SystemFillReleaseResponse.Unavailable))
            return
        }
        applyOsResult(resultIntent)
        pendingState.markDoneAndNotifyPark { finishActivity() }
        onOutcome(SystemFillOutcome.done())
    }
}

class AutofillActivity : FlutterFragmentActivity() {
    private val results = ActivityResultBridge(this, withMedia = false)
    private val pendingState: AutofillPendingRequestState = AutofillPendingRequestState(
        onNotify = { onAck -> host.notifyPendingFillRequestChanged(onAck) },
    )
    private val completionCoordinator: SystemFillCompletionCoordinator by lazy {
        SystemFillCompletionCoordinator(
            backend = SystemAutofillNative,
            fillExecutor = SystemAutofillNative.fillExecutor,
            mainPoster = defaultMainDispatcher(),
            prepareBackend = { SystemAutofillNative.ensureLoaded(applicationContext) },
        )
    }
    private val host: AndroidHostWiring = AndroidHostWiring(
        activity = this,
        sessionPort = object : SystemFillSessionPort {
            override fun pendingRequest(): Map<String, Any?>? =
                pendingState.pendingRequestResponse(
                    isFinishing = isFinishing,
                    isDestroyed = isDestroyed,
                ) { AutofillIntentContract.toPendingMap(intent) }

            override fun completeFill(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) {
                this@AutofillActivity.completeFill(args, callback)
            }

            override fun cancelFill() {
                this@AutofillActivity.cancelFill()
            }

            override fun completePasskeyAssert(
                args: Map<*, *>?,
                callback: (Map<String, Any?>?) -> Unit,
            ) {
                this@AutofillActivity.completePasskeyAssert(args, callback)
            }

            override fun completePasskeyCreate(
                args: Map<*, *>?,
                callback: (Map<String, Any?>?) -> Unit,
            ) {
                this@AutofillActivity.completePasskeyCreate(args, callback)
            }

            override fun failPasskeyRequest(args: Map<*, *>?) {
                this@AutofillActivity.failPasskeyRequest(args)
            }
        },
    )
    private var engineLease: EngineLease? = null
    private val finished = AtomicBoolean(false)

    private fun finishOnce() {
        if (finished.compareAndSet(false, true) && !isFinishing && !isDestroyed) {
            finish()
        }
    }

    override fun getDartEntrypointFunctionName(): String = "autofillMain"

    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val acquired = AutofillEngineCache.shared(context.applicationContext).acquire {
            AndroidFlutterEngineHandle(FlutterEngine(context.applicationContext))
        }
        engineLease = acquired.lease
        return (acquired.handle as AndroidFlutterEngineHandle).engine
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        SystemAutofillNative.preloadAsync(applicationContext)
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        WindowSecurity.applySecureFlag(this)
        AndroidPlatformHost.shared?.attachActivity(this, results, hasMedia = false)
    }

    override fun onResume() {
        super.onResume()
        AndroidPlatformHost.wakeNow()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        host.install(flutterEngine)
        host.notifyPendingFillRequestChanged()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        finished.set(false)
        setIntent(intent)
        pendingState.onNewRequest()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        pendingState.onDetached()
        host.detachChannels()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Dart sends only the entry token and the user confirmation flag. Confirmation tokens
     * and credentials are resolved through JNI on `fillExecutor`; OS results run on main thread.
     */
    private fun completeFill(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) {
        val sourceIntent = Intent(intent)
        val mode = sourceIntent.getStringExtra(AutofillIntentContract.EXTRA_MODE)
        completionCoordinator.completeFill(
            pendingState = pendingState,
            mode = mode,
            args = args,
            isActivityGone = { isFinishing || isDestroyed },
            buildCredentialAuthIntent = { entryToken, title, username, confirmationToken ->
                AutofillIntentContract.buildCredentialAuthResult(
                    activity = this,
                    sourceIntent = sourceIntent,
                    entryToken = entryToken,
                    title = title,
                    username = username,
                    confirmationToken = confirmationToken,
                )
            },
            buildReleaseIntent = { released ->
                AutofillIntentContract.buildSuccessResultIntent(
                    sourceIntent = sourceIntent,
                    username = released.username,
                    password = released.password,
                    totp = released.totp,
                )
            },
            applyOsResult = { resultIntent -> setResult(RESULT_OK, resultIntent) },
            finishActivity = ::finishOnce,
            onOutcome = callback,
        )
    }

    private fun completePasskeyAssert(
        args: Map<*, *>?,
        callback: (Map<String, Any?>?) -> Unit,
    ) {
        val attemptEpoch = pendingState.beginCompleteAttempt()
        if (attemptEpoch == null) {
            callback(null)
            return
        }
        val entryToken = args?.get("entryToken") as? String
        if (entryToken.isNullOrEmpty()) {
            pendingState.finishCompleteAttempt(attemptEpoch, canSettle = false)
            pendingState.markNonReusable()
            callback(null)
            return
        }
        val confirmed = args["confirmed"] as? Boolean ?: false
        val title = args["title"] as? String ?: ""
        val username = args["username"] as? String ?: ""
        val sourceIntent = Intent(intent)
        val isPasskeyAuth = sourceIntent.getStringExtra(AutofillIntentContract.EXTRA_MODE) ==
            AutofillIntentContract.MODE_PASSKEY_AUTH
        val mainPoster = defaultMainDispatcher()
        try {
            SystemAutofillNative.fillExecutor.execute {
                val outcome = try {
                    SystemAutofillNative.ensureLoaded(applicationContext)
                    val nowMs = System.currentTimeMillis()
                    val confirmationToken = if (confirmed) {
                        when (val c = SystemAutofillNative.passkeyConfirmAssert(entryToken, nowMs)) {
                            is PasskeyConfirmAssertResponse.Confirmed -> c.confirmationToken
                            is PasskeyConfirmAssertResponse.Error -> return@execute mainPoster {
                                if (isFinishing || isDestroyed || !pendingState.finishCompleteAttempt(attemptEpoch, canSettle = true)) {
                                    callback(null)
                                    return@mainPoster
                                }
                                pendingState.markNonReusable()
                                callback(PasskeyProtocol.outcomeFromError(c.error))
                            }
                        }
                    } else {
                        null
                    }
                    if (isPasskeyAuth) {
                        confirmationToken to null
                    } else {
                        when (val signed = SystemAutofillNative.passkeySignAssert(entryToken, confirmationToken, nowMs)) {
                            is PasskeySignAssertResponse.Signed -> null to signed.authenticationResponseJson
                            is PasskeySignAssertResponse.NeedsConfirmation -> {
                                return@execute mainPoster {
                                    if (isFinishing || isDestroyed || !pendingState.finishCompleteAttempt(attemptEpoch, canSettle = true)) {
                                        callback(null)
                                        return@mainPoster
                                    }
                                    callback(
                                        mapOf(
                                            "status" to "needsConfirmation",
                                            "targetLabel" to (signed.appId ?: signed.rpId),
                                            "entryTitle" to signed.entryTitle,
                                        ),
                                    )
                                }
                            }
                            is PasskeySignAssertResponse.Error -> {
                                return@execute mainPoster {
                                    if (isFinishing || isDestroyed || !pendingState.finishCompleteAttempt(attemptEpoch, canSettle = true)) {
                                        callback(null)
                                        return@mainPoster
                                    }
                                    pendingState.markNonReusable()
                                    callback(PasskeyProtocol.outcomeFromError(signed.error))
                                }
                            }
                        }
                    }
                } catch (_: Throwable) {
                    null
                }
                mainPoster {
                    if (isFinishing || isDestroyed || !pendingState.finishCompleteAttempt(attemptEpoch, canSettle = outcome != null)) {
                        if (outcome == null && !isFinishing && !isDestroyed) {
                            pendingState.markNonReusable()
                        }
                        callback(null)
                        return@mainPoster
                    }
                    val (confirmationToken, authJson) = requireNotNull(outcome)
                    val resultIntent = if (isPasskeyAuth) {
                        AutofillIntentContract.buildPasskeyAuthResult(
                            activity = this,
                            sourceIntent = sourceIntent,
                            entryToken = entryToken,
                            title = title,
                            username = username,
                            confirmationToken = confirmationToken,
                        )
                    } else {
                        AutofillIntentContract.buildPasskeyAssertResult(requireNotNull(authJson))
                    }
                    if (resultIntent == null) {
                        pendingState.markNonReusable()
                        callback(PasskeyProtocol.outcomeFromError("unavailable"))
                        return@mainPoster
                    }
                    setResult(RESULT_OK, resultIntent)
                    pendingState.markDoneAndNotifyPark { finishOnce() }
                    callback(SystemFillOutcome.done())
                }
            }
        } catch (_: Throwable) {
            pendingState.finishCompleteAttempt(attemptEpoch, canSettle = false)
            pendingState.markNonReusable()
            callback(null)
        }
    }

    private fun completePasskeyCreate(
        args: Map<*, *>?,
        callback: (Map<String, Any?>?) -> Unit,
    ) {
        val attemptEpoch = pendingState.beginCompleteAttempt()
        if (attemptEpoch == null) {
            callback(null)
            return
        }
        val sessionId = args?.get("sessionId") as? String
        if (sessionId.isNullOrEmpty()) {
            pendingState.finishCompleteAttempt(attemptEpoch, canSettle = false)
            pendingState.markNonReusable()
            callback(null)
            return
        }
        val mainPoster = defaultMainDispatcher()
        try {
            SystemAutofillNative.fillExecutor.execute {
                val response = try {
                    SystemAutofillNative.ensureLoaded(applicationContext)
                    SystemAutofillNative.passkeyTakeCreateResponse(
                        sessionId = sessionId,
                        nowMs = System.currentTimeMillis(),
                    )
                } catch (_: Throwable) {
                    null
                }
                mainPoster {
                    if (isFinishing || isDestroyed || !pendingState.finishCompleteAttempt(attemptEpoch, canSettle = response != null)) {
                        if (response == null && !isFinishing && !isDestroyed) {
                            pendingState.markNonReusable()
                        }
                        callback(null)
                        return@mainPoster
                    }
                    when (response) {
                        is PasskeyTakeCreateResponse.Ready -> {
                            val resultIntent = AutofillIntentContract.buildPasskeyCreateResult(
                                response.registrationResponseJson,
                            )
                            if (resultIntent == null) {
                                pendingState.markNonReusable()
                                callback(PasskeyProtocol.outcomeFromError("unavailable"))
                                return@mainPoster
                            }
                            setResult(RESULT_OK, resultIntent)
                            pendingState.markDoneAndNotifyPark { finishOnce() }
                            callback(SystemFillOutcome.done())
                        }
                        is PasskeyTakeCreateResponse.Error -> {
                            pendingState.markNonReusable()
                            callback(PasskeyProtocol.outcomeFromError(response.error))
                        }
                        null -> {
                            pendingState.markNonReusable()
                            callback(PasskeyProtocol.outcomeFromError("unavailable"))
                        }
                    }
                }
            }
        } catch (_: Throwable) {
            pendingState.finishCompleteAttempt(attemptEpoch, canSettle = false)
            pendingState.markNonReusable()
            callback(null)
        }
    }

    private fun failPasskeyRequest(args: Map<*, *>?) {
        val code = args?.get("error") as? String ?: "invalidRequest"
        val message = args?.get("message") as? String
        pendingState.markCancelled()
        engineLease?.let { lease ->
            AutofillEngineCache.shared(applicationContext).retire(lease)
        }
        val errIntent = Intent()
        when (intent.getStringExtra(AutofillIntentContract.EXTRA_MODE)) {
            AutofillIntentContract.MODE_PASSKEY_CREATE -> {
                PendingIntentHandler.setCreateCredentialException(
                    errIntent,
                    PasskeyProtocol.mapCreateException(code, message),
                )
                setResult(RESULT_CANCELED, errIntent)
            }
            AutofillIntentContract.MODE_PASSKEY_ASSERT -> {
                PendingIntentHandler.setGetCredentialException(
                    errIntent,
                    PasskeyProtocol.mapGetException(code, message),
                )
                setResult(RESULT_CANCELED, errIntent)
            }
            else -> setResult(RESULT_CANCELED)
        }
        finishOnce()
    }

    private fun cancelFill() {
        if (pendingState.exitDisposition == AutofillPendingRequestState.ExitDisposition.DONE) {
            pendingState.markNonReusable()
            engineLease?.let { lease ->
                AutofillEngineCache.shared(applicationContext).retire(lease)
            }
            finishOnce()
            return
        }
        pendingState.markCancelled()
        engineLease?.let { lease ->
            AutofillEngineCache.shared(applicationContext).retire(lease)
        }
        val cancelIntent = Intent()
        when (intent.getStringExtra(AutofillIntentContract.EXTRA_MODE)) {
            AutofillIntentContract.MODE_CREDENTIAL_AUTH,
            AutofillIntentContract.MODE_PASSKEY_AUTH,
            ->
                // Authentication step of a Begin request. androidx.credentials 1.5 has no
                // Begin exception setter; the platform treats RESULT_CANCELED as cancel.
                setResult(RESULT_CANCELED)
            AutofillIntentContract.MODE_CREDENTIAL_ENTRY,
            AutofillIntentContract.MODE_PASSKEY_ASSERT,
            -> {
                PendingIntentHandler.setGetCredentialException(
                    cancelIntent,
                    GetCredentialCancellationException(),
                )
                setResult(RESULT_CANCELED, cancelIntent)
            }
            AutofillIntentContract.MODE_PASSKEY_CREATE -> {
                PendingIntentHandler.setCreateCredentialException(
                    cancelIntent,
                    CreateCredentialCancellationException(),
                )
                setResult(RESULT_CANCELED, cancelIntent)
            }
            else -> setResult(RESULT_CANCELED)
        }
        finishOnce()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        AutofillEngineCache.shared(applicationContext).onTrimMemory(level)
    }

    override fun onLowMemory() {
        super.onLowMemory()
        AutofillEngineCache.shared(applicationContext).onLowMemory()
    }

    override fun onDestroy() {
        val reusable = pendingState.isReusableOnDestroy(isFinishing)
        pendingState.onDetached()
        AndroidPlatformHost.shared?.detachActivity(this)
        super.onDestroy()
        host.release()
        engineLease?.let { lease ->
            AutofillEngineCache.shared(applicationContext).release(lease, reusable = reusable)
        }
        engineLease = null
    }
}
