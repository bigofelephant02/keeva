package tech.taicheng.keelune

import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ApplicationInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

private class FakeSettingsPort(
    var currentStatus: SystemFillStatusSnapshot = SystemFillStatusSnapshot(
        autofillEnabled = true,
    ),
    var openResult: Boolean = true,
) : SystemFillSettingsPort {
    var openCalls = 0
    override fun status(): SystemFillStatusSnapshot = currentStatus
    override fun openSystemSettings(): Boolean {
        openCalls++
        return openResult
    }
}

private class FakeSessionPort(
    var pending: Map<String, Any?>? = mapOf("mode" to "autofill"),
    var completeSucceeds: Boolean = true,
) : SystemFillSessionPort {
    val completedArgs = mutableListOf<Map<*, *>?>()
    var cancelledCount = 0

    override fun pendingRequest(): Map<String, Any?>? = pending

    override fun completeFill(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) {
        completedArgs += args
        callback(if (completeSucceeds) SystemFillOutcome.done() else null)
    }

    override fun cancelFill() {
        cancelledCount++
    }
}

class SystemFillBridgeTest {
    @Test
    fun getStatusAndOpenSettingsDispatchCleanlyWithoutUnusedSupportedFields() {
        val settings = FakeSettingsPort()
        val handler = SystemFillBridgeHandler(settingsPort = settings)

        val status = handler.dispatch("getSystemFillStatus", null) as DispatchResult.Success
        @Suppress("UNCHECKED_CAST")
        val map = status.value as Map<String, Any>
        assertEquals(true, map["autofillEnabled"])
        assertFalse(map.containsKey("autofillSupported"))
        assertFalse(map.containsKey("credentialProviderSupported"))

        val opened = handler.dispatch("openSystemFillSettings", null) as DispatchResult.Success
        assertEquals(true, opened.value)
        assertEquals(1, settings.openCalls)
    }

    @Test
    fun sessionMethodsForwardAndRejectWhenNeeded() {
        val settings = FakeSettingsPort()
        val session = FakeSessionPort()
        val handler = SystemFillBridgeHandler(settingsPort = settings, sessionPort = session)

        val pending = handler.dispatch("getPendingFillRequest", null) as DispatchResult.Success
        @Suppress("UNCHECKED_CAST")
        assertEquals("autofill", (pending.value as Map<String, Any?>)["mode"])

        val completed = handler.dispatch(
            "completeFill",
            mapOf("entryToken" to "tok", "confirmed" to false),
        )
        assertEquals(DispatchResult.Success(mapOf("status" to "done")), completed)
        assertEquals(1, session.completedArgs.size)

        session.completeSucceeds = false
        val failed = handler.dispatch("completeFill", mapOf("username" to "alice"))
        assertEquals(DispatchResult.Error("failed"), failed)

        val cancelled = handler.dispatch("cancelFill", null)
        assertTrue(cancelled is DispatchResult.Success)
        assertEquals(1, session.cancelledCount)
    }

    @Test
    fun settingsOnlyHandlerReturnsNullPendingAndNotImplementedForUnknown() {
        val handler = SystemFillBridgeHandler(settingsPort = FakeSettingsPort())
        val pending = handler.dispatch("getPendingFillRequest", null) as DispatchResult.Success
        assertNull(pending.value)
        assertEquals(DispatchResult.NotImplemented, handler.dispatch("unknownMethod", null))
    }

    private class FakeBackend(
        var confirmResponse: SystemFillConfirmResponse = SystemFillConfirmResponse.InvalidToken,
        var releaseResponse: SystemFillReleaseResponse = SystemFillReleaseResponse.Unavailable,
    ) : SystemAutofillBackend {
        val confirmCalls = mutableListOf<String>()
        val releaseCalls = mutableListOf<Pair<String, String?>>()

        override fun privilegedBrowserAllowlist(): String = """{"apps":[]}"""

        override fun classifyAssist(packageName: String, nodes: List<RawAssistNode>): SystemClassifyAssistResponse =
            SystemClassifyAssistResponse.None

        override fun query(request: SystemFillQueryRequest, nowMs: Long): SystemFillQueryResponse =
            SystemFillQueryResponse.InvalidRequest

        override fun confirm(entryToken: String, nowMs: Long): SystemFillConfirmResponse {
            confirmCalls += entryToken
            return confirmResponse
        }

        override fun release(
            entryToken: String,
            confirmationToken: String?,
            nowMs: Long,
        ): SystemFillReleaseResponse {
            releaseCalls += entryToken to confirmationToken
            return releaseResponse
        }

        override fun clear() = Unit
    }

    @Test
    fun unconfirmedReleaseSkipsConfirmAndKeepsCredentialsInsideHost() {
        val backend = FakeBackend(
            releaseResponse = SystemFillReleaseResponse.Released("alice", "synthetic-password", "123456"),
        )
        var seen: SystemFillReleaseResponse.Released? = null
        val outcome = SystemFillOutcome.confirmAndRelease(
            backend = backend,
            entryToken = "tok",
            confirmed = false,
            nowMs = 7L,
        ) {
            seen = it
            true
        }
        assertEquals(mapOf("status" to "done"), outcome)
        assertEquals("synthetic-password", seen?.password)
        assertTrue(backend.confirmCalls.isEmpty())
        assertEquals(listOf("tok" to null), backend.releaseCalls)
        assertTrue(outcome.values.none { it == "synthetic-password" })
    }

    @Test
    fun confirmedReleaseCallsNativeConfirmFirstAndPassesOpaqueConfirmationToken() {
        val backend = FakeBackend(
            confirmResponse = SystemFillConfirmResponse.Confirmed("opaque-confirm-1"),
            releaseResponse = SystemFillReleaseResponse.Released("alice", "synthetic-password", null),
        )
        val outcome = SystemFillOutcome.confirmAndRelease(
            backend = backend,
            entryToken = "tok",
            confirmed = true,
            nowMs = 9L,
        ) { true }
        assertEquals(mapOf("status" to "done"), outcome)
        assertEquals(listOf("tok"), backend.confirmCalls)
        assertEquals(listOf("tok" to "opaque-confirm-1"), backend.releaseCalls)
    }

    @Test
    fun confirmedReleaseAbortsWithoutCallingReleaseWhenConfirmFails() {
        for ((confirmResp, expectedStatus) in listOf(
            SystemFillConfirmResponse.Locked to mapOf("status" to "locked"),
            SystemFillConfirmResponse.InvalidToken to mapOf("status" to "invalidToken"),
            SystemFillConfirmResponse.Expired to mapOf("status" to "expired"),
            SystemFillConfirmResponse.Unavailable to mapOf("status" to "unavailable"),
            SystemFillConfirmResponse.NeedsConfirmation("target", "entry") to mapOf(
                "status" to "needsConfirmation",
                "targetLabel" to "target",
                "entryTitle" to "entry",
            ),
        )) {
            val backend = FakeBackend(confirmResponse = confirmResp)
            val outcome = SystemFillOutcome.confirmAndRelease(
                backend = backend,
                entryToken = "tok",
                confirmed = true,
                nowMs = 9L,
            ) { error("must not release on failed confirm") }
            assertEquals(expectedStatus, outcome)
            assertEquals(listOf("tok"), backend.confirmCalls)
            assertTrue(backend.releaseCalls.isEmpty())
        }
    }

    @Test
    fun credentialAuthCompletionHandlesAllFourConfirmationAndCallbackBranches() {
        // 1. confirmed=false, callback=true -> done without calling confirm or release.
        val noConfirmBackend = FakeBackend()
        var capturedToken: String? = "sentinel"
        val unconfirmedOk = SystemFillOutcome.completeCredentialAuth(
            backend = noConfirmBackend,
            entryToken = "tok-1",
            confirmed = false,
            nowMs = 10L,
        ) { token ->
            capturedToken = token
            true
        }
        assertEquals(mapOf("status" to "done"), unconfirmedOk)
        assertNull(capturedToken)
        assertTrue(noConfirmBackend.confirmCalls.isEmpty())
        assertTrue(noConfirmBackend.releaseCalls.isEmpty())

        // 2. confirmed=false, callback=false -> unavailable without calling confirm or release.
        val unconfirmedFail = SystemFillOutcome.completeCredentialAuth(
            backend = noConfirmBackend,
            entryToken = "tok-1",
            confirmed = false,
            nowMs = 10L,
        ) { false }
        assertEquals(mapOf("status" to "unavailable"), unconfirmedFail)
        assertTrue(noConfirmBackend.confirmCalls.isEmpty())
        assertTrue(noConfirmBackend.releaseCalls.isEmpty())

        // 3. confirmed=true, Confirmed(token), callback=true -> done.
        val okBackend = FakeBackend(
            confirmResponse = SystemFillConfirmResponse.Confirmed("confirm-tok-xyz"),
        )
        val confirmedOk = SystemFillOutcome.completeCredentialAuth(
            backend = okBackend,
            entryToken = "tok-1",
            confirmed = true,
            nowMs = 10L,
        ) { token ->
            capturedToken = token
            true
        }
        assertEquals(mapOf("status" to "done"), confirmedOk)
        assertEquals("confirm-tok-xyz", capturedToken)
        assertEquals(listOf("tok-1"), okBackend.confirmCalls)
        assertTrue(okBackend.releaseCalls.isEmpty())

        // 4. confirmed=true, Confirmed(token), callback=false -> unavailable.
        val confirmedCallbackFail = SystemFillOutcome.completeCredentialAuth(
            backend = okBackend,
            entryToken = "tok-1",
            confirmed = true,
            nowMs = 10L,
        ) { false }
        assertEquals(mapOf("status" to "unavailable"), confirmedCallbackFail)

        // 5. confirmed=true with Core failure -> forwards exact Core error without invoking callback.
        val lockedBackend = FakeBackend(confirmResponse = SystemFillConfirmResponse.Locked)
        val lockedOutcome = SystemFillOutcome.completeCredentialAuth(
            backend = lockedBackend,
            entryToken = "tok-1",
            confirmed = true,
            nowMs = 10L,
        ) {
            error("must not build credential auth result when Core rejects confirm")
        }
        assertEquals(mapOf("status" to "locked"), lockedOutcome)
    }

    @Test
    fun credentialAuthConfirmationTokenValidationAllowsNullRejectsBlankAndKeepsOpaqueToken() {
        assertEquals(
            AutofillIntentContract.ConfirmationTokenValidation.Omit,
            AutofillIntentContract.validateConfirmationToken(null),
        )
        assertEquals(
            AutofillIntentContract.ConfirmationTokenValidation.Reject,
            AutofillIntentContract.validateConfirmationToken(""),
        )
        assertEquals(
            AutofillIntentContract.ConfirmationTokenValidation.Include("opaque-tok"),
            AutofillIntentContract.validateConfirmationToken("opaque-tok"),
        )
    }

    @Test
    fun releaseReportsUnavailableWhenNoResultCanBeBuilt() {
        val backend = FakeBackend(
            releaseResponse = SystemFillReleaseResponse.Released("alice", null, null),
        )
        val outcome = SystemFillOutcome.confirmAndRelease(backend, "tok", false, 7L) { false }
        assertEquals(mapOf("status" to "unavailable"), outcome)
    }

    @Test
    fun releaseMapsStructuredFailures() {
        fun status(response: SystemFillReleaseResponse) =
            SystemFillOutcome.confirmAndRelease(
                FakeBackend(releaseResponse = response),
                "t",
                false,
                0L,
            ) { true }
        assertEquals(
            mapOf(
                "status" to "needsConfirmation",
                "targetLabel" to "other.invalid",
                "entryTitle" to "Entry",
            ),
            status(SystemFillReleaseResponse.NeedsConfirmation("other.invalid", "Entry")),
        )
        assertEquals(mapOf("status" to "locked"), status(SystemFillReleaseResponse.Locked))
        assertEquals(mapOf("status" to "expired"), status(SystemFillReleaseResponse.Expired))
        assertEquals(mapOf("status" to "invalidToken"), status(SystemFillReleaseResponse.InvalidToken))
        assertEquals(mapOf("status" to "unavailable"), status(SystemFillReleaseResponse.Unavailable))
    }

    @Test
    fun credentialQueryBuilderForwardsRawCallingOriginWithoutKotlinUriParsing() {
        val req = buildCredentialQueryRequest(
            appId = "com.android.chrome",
            rawCallingOrigin = "https://LOGIN.Example.Invalid:443/",
        )
        assertEquals("com.android.chrome", req.appId)
        assertEquals("https://LOGIN.Example.Invalid:443/", req.rawVerifiedOrigin)
        assertNull(req.webDomain)
        assertNull(req.webScheme)
        assertEquals(SystemFillFieldSet.USERNAME_PASSWORD, req.fieldSet)
        assertTrue(req.requireUsernameAndPassword)
    }

    @Test
    fun autofillPendingRequestStateClearsAndRefreshesOnDoneWithoutClearingDuringPause() {
        var refreshCalls = 0
        val state = AutofillPendingRequestState { ack ->
            refreshCalls += 1
            ack?.invoke(true)
        }
        val rawMap = mapOf<String, Any?>("mode" to "autofill", "appId" to "com.example.app")

        // Initial active state exposes pending map.
        assertEquals(rawMap, state.currentMapOrNull { rawMap })
        assertFalse(state.isReusableOnDestroy(isFinishing = true))

        // Non-reusable error keeps request map alive for retry while marking disposition non-reusable.
        state.markNonReusable()
        assertEquals(rawMap, state.currentMapOrNull { rawMap })
        assertFalse(state.isReusableOnDestroy(isFinishing = true))

        // Successful "done" clears pending request immediately and fires refresh signal so Dart parks.
        state.markDoneAndNotifyPark()
        assertNull(state.currentMapOrNull { rawMap })
        assertEquals(1, refreshCalls)
        assertTrue(state.isReusableOnDestroy(isFinishing = true))
        assertFalse(state.isReusableOnDestroy(isFinishing = false))

        // New intent restores pending request and emits refresh signal.
        state.onNewRequest()
        assertEquals(rawMap, state.currentMapOrNull { rawMap })
        assertEquals(2, refreshCalls)
        assertFalse(state.isReusableOnDestroy(isFinishing = true))
    }

    @Test
    fun buildCredentialAuthResultForwardsContextExtrasKeepsOpaqueTokenAndOmitsUnusedFlags() {
        val capturedSpecs = mutableListOf<FillIntentSpec>()
        val capturedDisplays = mutableListOf<Pair<String, String?>>()
        val sourceContext = CredentialAuthSourceContext(
            appId = "com.android.chrome",
            rawCallingOrigin = "https://LOGIN.Example.Invalid:443/",
            fieldSet = SystemFillFieldSet.USERNAME_PASSWORD.wire,
            requireUsernameAndPassword = true,
            targetLabel = "login.example.invalid",
        )
        val host = object : CredentialAuthHost {
            override fun hasPasswordOption(): Boolean = true
            override fun readSourceContext(): CredentialAuthSourceContext = sourceContext
            override fun fallbackTitle(): String = "Synthetic Fallback"
            override fun createCredentialAuthResult(
                spec: FillIntentSpec,
                entryTitle: String,
                displayName: String?,
            ): Intent {
                capturedSpecs += spec
                capturedDisplays += entryTitle to displayName
                return Intent()
            }
        }

        // Empty confirmation token must still be rejected.
        assertNull(
            AutofillIntentContract.buildCredentialAuthResultWith(
                host = host,
                entryToken = "entry-tok-1",
                title = "Example",
                username = "alice",
                confirmationToken = "",
            ),
        )
        assertTrue(capturedSpecs.isEmpty())

        // Confirmed opaque token + null unconfirmed path both forward full source context.
        AutofillIntentContract.buildCredentialAuthResultWith(
            host = host,
            entryToken = "entry-tok-1",
            title = "Example",
            username = "alice",
            confirmationToken = "opaque-confirm-1",
        )
        AutofillIntentContract.buildCredentialAuthResultWith(
            host = host,
            entryToken = "entry-tok-2",
            title = "Example 2",
            username = "bob",
            confirmationToken = null,
        )

        assertEquals(2, capturedSpecs.size)
        assertEquals("Example" to "alice", capturedDisplays[0])
        val confirmedSpec = capturedSpecs[0]
        assertEquals(AutofillFastPathActivity::class.java, confirmedSpec.targetActivity)
        assertEquals(AutofillIntentContract.MODE_CREDENTIAL_ENTRY, confirmedSpec.mode)
        assertEquals("com.android.chrome", confirmedSpec.appId)
        assertEquals("https://LOGIN.Example.Invalid:443/", confirmedSpec.rawCallingOrigin)
        assertEquals(SystemFillFieldSet.USERNAME_PASSWORD.wire, confirmedSpec.fieldSet)
        assertTrue(confirmedSpec.requireUsernameAndPassword)
        assertEquals("login.example.invalid", confirmedSpec.targetLabel)
        assertEquals("entry-tok-1", confirmedSpec.entryToken)
        assertEquals("opaque-confirm-1", confirmedSpec.confirmationToken)
        assertEquals(PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE, confirmedSpec.flags)
        assertFalse(confirmedSpec.identifier.isNullOrEmpty())
        assertFalse(confirmedSpec.action.isNullOrEmpty())

        val unconfirmedSpec = capturedSpecs[1]
        assertNull(unconfirmedSpec.confirmationToken)
        assertNotEquals(confirmedSpec.requestCode, unconfirmedSpec.requestCode)
        assertNotEquals(confirmedSpec.identifier, unconfirmedSpec.identifier)
        assertNotEquals(confirmedSpec.action, unconfirmedSpec.action)

        // Fallback pending map exposes context + entryToken without removed flags or leaking confirmationToken.
        val fallbackMap = confirmedSpec.toPendingMapFields()
        assertEquals("com.android.chrome", fallbackMap["appId"])
        assertEquals("https://LOGIN.Example.Invalid:443/", fallbackMap["rawCallingOrigin"])
        assertEquals(SystemFillFieldSet.USERNAME_PASSWORD.wire, fallbackMap["fieldSet"])
        assertEquals(true, fallbackMap["requireUsernameAndPassword"])
        assertEquals("login.example.invalid", fallbackMap["targetLabel"])
        assertEquals("entry-tok-1", fallbackMap["pendingEntryToken"])
        assertFalse(fallbackMap.containsKey("webOriginVerifiedByOs"))
        assertFalse(fallbackMap.containsKey("pendingRequiresConfirmation"))
        assertFalse(fallbackMap.containsKey("confirmationToken"))
    }

    @Test
    fun completionCoordinatorRunsJniOffMainThreadDeliversOsResultOnMainAndGuardsAgainstCancelRace() {
        val fillThread = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "test-fill-worker")
        }
        val mainThread = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "test-main-ui")
        }
        try {
            // 1. NeedsConfirmation followed by confirmed=true retry succeeds on fillThread and settles on mainThread.
            val jniThreads = mutableListOf<String>()
            val osThreads = mutableListOf<String>()
            val backend = object : SystemAutofillBackend {
                override fun privilegedBrowserAllowlist(): String = """{"apps":[]}"""
                override fun classifyAssist(packageName: String, nodes: List<RawAssistNode>) =
                    SystemClassifyAssistResponse.None
                override fun query(request: SystemFillQueryRequest, nowMs: Long) =
                    SystemFillQueryResponse.InvalidRequest
                override fun confirm(entryToken: String, nowMs: Long): SystemFillConfirmResponse {
                    jniThreads += Thread.currentThread().name
                    return SystemFillConfirmResponse.Confirmed("confirm-1")
                }
                override fun release(
                    entryToken: String,
                    confirmationToken: String?,
                    nowMs: Long,
                ): SystemFillReleaseResponse {
                    jniThreads += Thread.currentThread().name
                    return if (confirmationToken == null) {
                        SystemFillReleaseResponse.NeedsConfirmation("target.invalid", "Entry")
                    } else {
                        SystemFillReleaseResponse.Released("alice", "pw", null)
                    }
                }
                override fun clear() = Unit
            }
            val coordinator = SystemFillCompletionCoordinator(
                backend = backend,
                fillExecutor = fillThread,
                mainPoster = { r -> mainThread.execute(r) },
                nowMsProvider = { 100L },
            )
            val state = AutofillPendingRequestState { ack -> ack?.invoke(true) }
            val step1Done = CountDownLatch(1)
            val step1Outcome = AtomicReference<Map<String, Any?>?>()
            coordinator.completeFill(
                pendingState = state,
                mode = AutofillIntentContract.MODE_AUTOFILL,
                args = mapOf("entryToken" to "tok-1", "confirmed" to false),
                isActivityGone = { false },
                buildCredentialAuthIntent = { _, _, _, _ -> null },
                buildReleaseIntent = { Intent() },
                applyOsResult = { osThreads += Thread.currentThread().name },
                finishActivity = {},
                onOutcome = {
                    step1Outcome.set(it)
                    step1Done.countDown()
                },
            )
            assertTrue(step1Done.await(2, TimeUnit.SECONDS))
            assertEquals("needsConfirmation", step1Outcome.get()?.get("status"))
            assertTrue(state.hasPending)

            val step2Done = CountDownLatch(1)
            val step2Outcome = AtomicReference<Map<String, Any?>?>()
            coordinator.completeFill(
                pendingState = state,
                mode = AutofillIntentContract.MODE_AUTOFILL,
                args = mapOf("entryToken" to "tok-1", "confirmed" to true),
                isActivityGone = { false },
                buildCredentialAuthIntent = { _, _, _, _ -> null },
                buildReleaseIntent = {
                    osThreads += Thread.currentThread().name
                    Intent()
                },
                applyOsResult = { osThreads += Thread.currentThread().name },
                finishActivity = {},
                onOutcome = {
                    step2Outcome.set(it)
                    step2Done.countDown()
                },
            )
            assertTrue(step2Done.await(2, TimeUnit.SECONDS))
            assertEquals("done", step2Outcome.get()?.get("status"))
            assertTrue(jniThreads.all { it == "test-fill-worker" })
            assertEquals(listOf("test-main-ui", "test-main-ui"), osThreads)

            // 2. Mid-flight cancelFill must suppress late OS setResult and markDone.
            val releaseStarted = CountDownLatch(1)
            val allowReleaseFinish = CountDownLatch(1)
            val slowBackend = object : SystemAutofillBackend by backend {
                override fun release(
                    entryToken: String,
                    confirmationToken: String?,
                    nowMs: Long,
                ): SystemFillReleaseResponse {
                    releaseStarted.countDown()
                    allowReleaseFinish.await(2, TimeUnit.SECONDS)
                    return SystemFillReleaseResponse.Released("alice", "pw", null)
                }
            }
            val raceState = AutofillPendingRequestState { ack -> ack?.invoke(true) }
            val osApplyCount = AtomicInteger(0)
            val raceDone = CountDownLatch(1)
            val raceOutcome = AtomicReference<Map<String, Any?>?>(mapOf("sentinel" to true))
            SystemFillCompletionCoordinator(
                backend = slowBackend,
                fillExecutor = fillThread,
                mainPoster = { r -> mainThread.execute(r) },
            ).completeFill(
                pendingState = raceState,
                mode = AutofillIntentContract.MODE_AUTOFILL,
                args = mapOf("entryToken" to "tok-race", "confirmed" to false),
                isActivityGone = { false },
                buildCredentialAuthIntent = { _, _, _, _ -> null },
                buildReleaseIntent = { Intent() },
                applyOsResult = { osApplyCount.incrementAndGet() },
                finishActivity = { osApplyCount.incrementAndGet() },
                onOutcome = {
                    raceOutcome.set(it)
                    raceDone.countDown()
                },
            )
            assertTrue(releaseStarted.await(2, TimeUnit.SECONDS))
            raceState.markCancelled()
            allowReleaseFinish.countDown()
            assertTrue(raceDone.await(2, TimeUnit.SECONDS))
            assertNull(raceOutcome.get())
            assertEquals(0, osApplyCount.get())
        } finally {
            fillThread.shutdownNow()
            mainThread.shutdownNow()
        }
    }

    @Test
    fun fastPathRunnerExecutesReleaseOffMainDeliversOnMainAndAppliesSecureFlagPolicy() {
        assertTrue(WindowSecurity.shouldApplySecureFlag(applicationFlags = 0))
        assertFalse(WindowSecurity.shouldApplySecureFlag(applicationFlags = ApplicationInfo.FLAG_DEBUGGABLE))

        val fillThread = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "test-fastpath-worker")
        }
        val mainThread = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "test-fastpath-main")
        }
        try {
            val workerName = AtomicReference<String?>()
            val mainName = AtomicReference<String?>()
            val done = CountDownLatch(1)
            val backend = object : SystemAutofillBackend {
                override fun privilegedBrowserAllowlist(): String = """{"apps":[]}"""
                override fun classifyAssist(packageName: String, nodes: List<RawAssistNode>) =
                    SystemClassifyAssistResponse.None
                override fun query(request: SystemFillQueryRequest, nowMs: Long) =
                    SystemFillQueryResponse.InvalidRequest
                override fun confirm(entryToken: String, nowMs: Long) =
                    SystemFillConfirmResponse.InvalidToken
                override fun release(
                    entryToken: String,
                    confirmationToken: String?,
                    nowMs: Long,
                ): SystemFillReleaseResponse {
                    workerName.set(Thread.currentThread().name)
                    return SystemFillReleaseResponse.Released("alice", "pw", null)
                }
                override fun clear() = Unit
            }
            AutofillFastPathRunner.execute(
                entryToken = "fast-tok",
                confirmationToken = null,
                fillExecutor = fillThread,
                mainPoster = { r -> mainThread.execute(r) },
                prepareBackend = {},
                backend = backend,
                nowMsProvider = { 10L },
                isActivityGone = { false },
                buildResultIntent = { Intent() },
                onSuccess = {
                    mainName.set(Thread.currentThread().name)
                    done.countDown()
                },
                onFallback = { error("expected success") },
            )
            assertTrue(done.await(2, TimeUnit.SECONDS))
            assertEquals("test-fastpath-worker", workerName.get())
            assertEquals("test-fastpath-main", mainName.get())

            // Missing token triggers fallback on main thread without touching fillExecutor.
            val fallbackDone = CountDownLatch(1)
            val fallbackThread = AtomicReference<String?>()
            AutofillFastPathRunner.execute(
                entryToken = "",
                confirmationToken = null,
                fillExecutor = { error("must not run on fillExecutor when token is empty") },
                mainPoster = { r -> mainThread.execute(r) },
                prepareBackend = {},
                backend = backend,
                nowMsProvider = { 10L },
                isActivityGone = { false },
                buildResultIntent = { Intent() },
                onSuccess = { error("must fallback") },
                onFallback = {
                    fallbackThread.set(Thread.currentThread().name)
                    fallbackDone.countDown()
                },
            )
            assertTrue(fallbackDone.await(2, TimeUnit.SECONDS))
            assertEquals("test-fastpath-main", fallbackThread.get())
        } finally {
            fillThread.shutdownNow()
            mainThread.shutdownNow()
        }
    }

    @Test
    fun autofillPendingRequestStateRequiresExplicitTrueAckBeforeTimeoutAndDetachForReuse() {
        class FakeParkScheduler : CacheIdleScheduler {
            var nowMs = 0L
            private var pendingTask: Pair<Long, Runnable>? = null
            override fun schedule(delayMs: Long, task: Runnable) {
                pendingTask = (nowMs + delayMs) to task
            }
            override fun cancel(task: Runnable) {
                if (pendingTask?.second === task) pendingTask = null
            }
            fun hasPending(): Boolean = pendingTask != null
            fun advanceBy(deltaMs: Long) {
                nowMs += deltaMs
                val current = pendingTask ?: return
                if (nowMs >= current.first) {
                    pendingTask = null
                    current.second.run()
                }
            }
        }

        // 1. Explicit true ack before 250ms timeout & before detach confirms reuse and finishes once.
        val scheduler1 = FakeParkScheduler()
        var pendingAck: ((Boolean) -> Unit)? = null
        val state1 = AutofillPendingRequestState(scheduler = scheduler1, parkTimeoutMs = 250L) { ack ->
            pendingAck = ack
        }
        var finishCount1 = 0
        state1.markDoneAndNotifyPark { finishCount1 += 1 }
        assertFalse(state1.isReusableOnDestroy(isFinishing = true))
        assertEquals(0, finishCount1)
        assertTrue(scheduler1.hasPending())

        requireNotNull(pendingAck).invoke(true)
        assertEquals(1, finishCount1)
        assertFalse(scheduler1.hasPending())
        assertTrue(state1.parkConfirmed)
        assertTrue(state1.isReusableOnDestroy(isFinishing = true))
        assertFalse(state1.isReusableOnDestroy(isFinishing = false))

        // Detach after confirmed ack keeps confirmed status; new request resets it.
        state1.onDetached()
        assertTrue(state1.isReusableOnDestroy(isFinishing = true))
        state1.onNewRequest()
        assertFalse(state1.parkConfirmed)
        assertFalse(state1.isReusableOnDestroy(isFinishing = true))

        // 2. False ack (e.g. null/false/error/notImplemented) finishes once and marks non-reusable.
        val scheduler2 = FakeParkScheduler()
        var ack2: ((Boolean) -> Unit)? = null
        val state2 = AutofillPendingRequestState(scheduler = scheduler2, parkTimeoutMs = 250L) { ack ->
            ack2 = ack
        }
        var finishCount2 = 0
        state2.markDoneAndNotifyPark { finishCount2 += 1 }
        requireNotNull(ack2).invoke(false)
        assertEquals(1, finishCount2)
        assertFalse(state2.parkConfirmed)
        assertFalse(state2.isReusableOnDestroy(isFinishing = true))

        // 3. 250ms timeout finishes once, evicts engine, and ignores late true ack.
        val scheduler3 = FakeParkScheduler()
        var ack3: ((Boolean) -> Unit)? = null
        val state3 = AutofillPendingRequestState(scheduler = scheduler3, parkTimeoutMs = 250L) { ack ->
            ack3 = ack
        }
        var finishCount3 = 0
        state3.markDoneAndNotifyPark { finishCount3 += 1 }
        scheduler3.advanceBy(249L)
        assertEquals(0, finishCount3)
        scheduler3.advanceBy(1L)
        assertEquals(1, finishCount3)
        assertFalse(state3.parkConfirmed)
        assertFalse(state3.isReusableOnDestroy(isFinishing = true))
        requireNotNull(ack3).invoke(true)
        assertEquals(1, finishCount3)
        assertFalse(state3.parkConfirmed)
        assertFalse(state3.isReusableOnDestroy(isFinishing = true))

        // 4. Detach before ack ignores late true ack and evicts engine.
        val scheduler4 = FakeParkScheduler()
        var ack4: ((Boolean) -> Unit)? = null
        val state4 = AutofillPendingRequestState(scheduler = scheduler4, parkTimeoutMs = 250L) { ack ->
            ack4 = ack
        }
        var finishCount4 = 0
        state4.markDoneAndNotifyPark { finishCount4 += 1 }
        state4.onDetached()
        requireNotNull(ack4).invoke(true)
        assertFalse(state4.parkConfirmed)
        assertFalse(state4.isReusableOnDestroy(isFinishing = true))

        // 5. Integration with AutofillEngineCache: unconfirmed/timeout/false evicts engine, true reuses warm slot.
        val engineScheduler = FakeParkScheduler()
        val cache = AutofillEngineCache(idleTtlMs = 60_000L, scheduler = engineScheduler)
        class TestEngineHandle : CachedEngineHandle {
            var destroyed = false
            override fun destroy() {
                destroyed = true
            }
        }
        val handles = mutableListOf<TestEngineHandle>()

        // Timeout / false -> release destroys engine immediately.
        val leaseTimeout = cache.acquire { TestEngineHandle().also(handles::add) }
        val timeoutState = AutofillPendingRequestState(scheduler = engineScheduler, parkTimeoutMs = 250L) {}
        timeoutState.markDoneAndNotifyPark {}
        engineScheduler.advanceBy(250L)
        timeoutState.onDetached()
        cache.release(leaseTimeout.lease, reusable = timeoutState.isReusableOnDestroy(isFinishing = true))
        assertTrue(handles[0].destroyed)

        // Confirmed ack before timeout & detach -> release keeps engine warm for reuse.
        val leaseConfirmed = cache.acquire { TestEngineHandle().also(handles::add) }
        var confirmAck: ((Boolean) -> Unit)? = null
        val confirmedState = AutofillPendingRequestState(scheduler = engineScheduler, parkTimeoutMs = 250L) {
            confirmAck = it
        }
        confirmedState.markDoneAndNotifyPark {}
        requireNotNull(confirmAck).invoke(true)
        val reusable = confirmedState.isReusableOnDestroy(isFinishing = true)
        confirmedState.onDetached()
        cache.release(leaseConfirmed.lease, reusable = reusable)
        assertFalse(handles[1].destroyed)

        val warmReacquire = cache.acquire { TestEngineHandle().also(handles::add) }
        assertTrue(warmReacquire.isWarm)
        assertEquals(2, handles.size)
        cache.release(warmReacquire.lease, reusable = false)
        assertTrue(handles[1].destroyed)
    }

    @Test
    fun getPendingFillRequestDistinguishesActiveParkedAndNullStates() {
        // 1. Missing sessionPort -> null.
        val noSessionHandler = SystemFillBridgeHandler(settingsPort = FakeSettingsPort(), sessionPort = null)
        assertEquals(DispatchResult.Success(null), noSessionHandler.dispatch("getPendingFillRequest", null))

        var isFinishing = false
        var isDestroyed = false
        var currentMap: Map<String, Any?>? = AutofillIntentContract.buildPendingMap(
            mode = AutofillIntentContract.MODE_AUTOFILL,
            appId = "com.example.app",
            webDomain = null,
            webScheme = null,
            rawCallingOrigin = null,
            fieldSet = SystemFillFieldSet.USERNAME_PASSWORD.wire,
            requireUsernameAndPassword = false,
            entryToken = null,
            targetLabel = "com.example.app",
        )
        val state = AutofillPendingRequestState { ack -> ack?.invoke(true) }
        val session = object : SystemFillSessionPort {
            override fun pendingRequest(): Map<String, Any?>? =
                state.pendingRequestResponse(isFinishing, isDestroyed) { currentMap }

            override fun completeFill(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) =
                callback(null)

            override fun cancelFill() = Unit
        }
        val handler = SystemFillBridgeHandler(settingsPort = FakeSettingsPort(), sessionPort = session)

        // 2. Active request -> existing map + state:"active".
        val activeResp = handler.dispatch("getPendingFillRequest", null) as DispatchResult.Success
        @Suppress("UNCHECKED_CAST")
        val activeMap = activeResp.value as Map<String, Any?>
        assertEquals("active", activeMap["state"])
        assertEquals(AutofillIntentContract.MODE_AUTOFILL, activeMap["mode"])
        assertEquals("com.example.app", activeMap["appId"])

        // 3. Missing or empty mode while active -> null (must not report active or parked).
        val savedMap = currentMap
        currentMap = null
        assertEquals(DispatchResult.Success(null), handler.dispatch("getPendingFillRequest", null))
        currentMap = mapOf("mode" to "", "appId" to "com.example.app")
        assertEquals(DispatchResult.Success(null), handler.dispatch("getPendingFillRequest", null))
        currentMap = savedMap

        // 4. Finishing or destroyed while active -> null.
        isFinishing = true
        assertEquals(DispatchResult.Success(null), handler.dispatch("getPendingFillRequest", null))
        isFinishing = false
        isDestroyed = true
        assertEquals(DispatchResult.Success(null), handler.dispatch("getPendingFillRequest", null))
        isDestroyed = false

        // 5. Legitimately parked after markDoneAndNotifyPark (not finishing/destroyed) -> {state:"parked"}.
        state.markDoneAndNotifyPark {}
        val parkedResp = handler.dispatch("getPendingFillRequest", null) as DispatchResult.Success
        assertEquals(mapOf("state" to "parked"), parkedResp.value)

        // 6. Finishing or destroyed while parked -> null.
        isFinishing = true
        assertEquals(DispatchResult.Success(null), handler.dispatch("getPendingFillRequest", null))
        isFinishing = false
        isDestroyed = true
        assertEquals(DispatchResult.Success(null), handler.dispatch("getPendingFillRequest", null))
        isDestroyed = false

        // 7. Non-reusable disposition while !hasPending -> null (not parked).
        state.markNonReusable()
        assertEquals(DispatchResult.Success(null), handler.dispatch("getPendingFillRequest", null))

        // 8. New request restores active state.
        state.onNewRequest()
        val restoredResp = handler.dispatch("getPendingFillRequest", null) as DispatchResult.Success
        @Suppress("UNCHECKED_CAST")
        val restoredMap = restoredResp.value as Map<String, Any?>
        assertEquals("active", restoredMap["state"])
        assertEquals(AutofillIntentContract.MODE_AUTOFILL, restoredMap["mode"])
    }
}
