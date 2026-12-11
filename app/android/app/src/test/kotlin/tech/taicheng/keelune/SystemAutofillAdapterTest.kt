package tech.taicheng.keelune

import android.app.PendingIntent
import android.content.Intent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

class SystemAutofillAdapterTest {
    private class StubBackend(
        private val response: SystemFillQueryResponse,
        private val allowlist: String = """{"apps":[]}""",
    ) : SystemAutofillBackend {
        val queries = mutableListOf<SystemFillQueryRequest>()

        override fun privilegedBrowserAllowlist(): String = allowlist

        override fun classifyAssist(
            packageName: String,
            nodes: List<RawAssistNode>,
        ): SystemClassifyAssistResponse = SystemClassifyAssistResponse.None

        override fun query(request: SystemFillQueryRequest, nowMs: Long): SystemFillQueryResponse {
            queries += request
            return response
        }

        override fun confirm(entryToken: String, nowMs: Long): SystemFillConfirmResponse =
            SystemFillConfirmResponse.InvalidToken

        override fun release(
            entryToken: String,
            confirmationToken: String?,
            nowMs: Long,
        ): SystemFillReleaseResponse = SystemFillReleaseResponse.Unavailable

        override fun clear() = Unit
    }

    private data class RecordedAutofillDataset(
        val title: String,
        val subtitle: String,
        val spec: FillIntentSpec,
        val fieldIds: List<String>,
    )

    private class RecordingAutofillSink : AutofillResponseBuilder<String, List<RecordedAutofillDataset>> {
        private val datasets = mutableListOf<RecordedAutofillDataset>()

        override fun string(resId: Int): String = "str-$resId"

        override fun addDataset(
            title: String,
            subtitle: String,
            intentSpec: FillIntentSpec,
            fieldIds: List<String>,
        ) {
            datasets += RecordedAutofillDataset(title, subtitle, intentSpec, fieldIds)
        }

        override fun build(): List<RecordedAutofillDataset>? =
            if (datasets.isEmpty()) null else datasets.toList()
    }

    private sealed interface RecordedCredentialItem {
        val spec: FillIntentSpec

        data class AuthAction(val title: String, override val spec: FillIntentSpec) : RecordedCredentialItem
        data class Entry(
            val title: String,
            val displayName: String?,
            override val spec: FillIntentSpec,
        ) : RecordedCredentialItem
    }

    private class RecordingCredentialSink : CredentialResponseSink {
        val items = mutableListOf<RecordedCredentialItem>()

        override fun string(resId: Int): String = "str-$resId"

        override fun addAuthenticationAction(title: String, intentSpec: FillIntentSpec) {
            items += RecordedCredentialItem.AuthAction(title, intentSpec)
        }

        override fun addPasswordEntry(
            title: String,
            displayName: String?,
            intentSpec: FillIntentSpec,
        ) {
            items += RecordedCredentialItem.Entry(title, displayName, intentSpec)
        }
    }

    @Test
    fun autofillServiceRecreationPreservesProcessWideRequestCodesAndUniqueIntentIdentity() {
        val parsed = ParsedAutofillForm(
            appId = "com.android.chrome",
            webDomain = "example.invalid",
            webScheme = "https",
            usernameId = "user-id",
            passwordId = "pass-id",
            otpId = null,
            fieldSet = SystemFillFieldSet.USERNAME_PASSWORD,
        )
        val candidatesResponse = SystemFillQueryResponse.Candidates(
            targetLabel = "example.invalid",
            showAppSearch = true,
            items = listOf(
                SystemFillCandidateItem(
                    entryToken = "tok-fast",
                    title = "Fast Entry",
                    username = "alice",
                    primaryDisplay = "Fast Entry",
                    secondaryDisplay = "alice",
                    hasTotp = false,
                    matchLevel = SystemFillMatchLevel.HOST,
                    requiresConfirmation = false,
                ),
                SystemFillCandidateItem(
                    entryToken = "tok-confirm",
                    title = "Manual Entry",
                    username = "bob",
                    primaryDisplay = "Manual Entry",
                    secondaryDisplay = "bob",
                    hasTotp = false,
                    matchLevel = SystemFillMatchLevel.MANUAL,
                    requiresConfirmation = true,
                ),
            ),
        )
        val expectedFlags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE

        // First service instance: Locked + Candidates.
        val service1 = KeeluneAutofillService()
        val locked1 = requireNotNull(
            service1.fillWithBackend(
                backend = StubBackend(SystemFillQueryResponse.Locked(hasTargetVault = true)),
                parsed = parsed,
                nowMs = 100L,
                sink = RecordingAutofillSink(),
            ),
        )
        assertEquals(1, locked1.size)
        assertEquals(AutofillActivity::class.java, locked1[0].spec.targetActivity)
        assertNull(locked1[0].spec.entryToken)

        val candidates1 = requireNotNull(
            service1.fillWithBackend(
                backend = StubBackend(candidatesResponse),
                parsed = parsed,
                nowMs = 200L,
                sink = RecordingAutofillSink(),
            ),
        )
        assertEquals(3, candidates1.size)
        assertEquals(AutofillFastPathActivity::class.java, candidates1[0].spec.targetActivity)
        assertEquals(AutofillActivity::class.java, candidates1[1].spec.targetActivity)
        assertEquals(AutofillActivity::class.java, candidates1[2].spec.targetActivity)
        assertEquals(listOf("user-id", "pass-id"), candidates1[0].fieldIds)

        // Recreate a brand-new KeeluneAutofillService instance: request codes and intent identities must NOT reset or collide.
        val service2 = KeeluneAutofillService()
        val candidates2 = requireNotNull(
            service2.fillWithBackend(
                backend = StubBackend(candidatesResponse),
                parsed = parsed,
                nowMs = 300L,
                sink = RecordingAutofillSink(),
            ),
        )

        val allSpecs = (locked1 + candidates1 + candidates2).map { it.spec }
        assertEquals(allSpecs.size, allSpecs.map { it.requestCode }.toSet().size)
        assertEquals(allSpecs.size, allSpecs.map { it.identifier }.toSet().size)
        assertEquals(allSpecs.size, allSpecs.map { it.action }.toSet().size)
        assertTrue(allSpecs.all { !it.identifier.isNullOrEmpty() && !it.action.isNullOrEmpty() })
        assertTrue(allSpecs.all { it.flags == expectedFlags })
        assertTrue(allSpecs.all { !it.toPendingMapFields().containsKey("webOriginVerifiedByOs") })
        assertTrue(allSpecs.all { !it.toPendingMapFields().containsKey("pendingRequiresConfirmation") })

        // InvalidRequest returns null response.
        assertNull(
            service2.fillWithBackend(
                backend = StubBackend(SystemFillQueryResponse.InvalidRequest),
                parsed = parsed,
                nowMs = 400L,
                sink = RecordingAutofillSink(),
            ),
        )
    }

    @Test
    fun autofillServiceConsumesDisplayFieldsFallbackResourceAndShowAppSearch() {
        val parsed = ParsedAutofillForm(
            appId = "com.example.app",
            webDomain = null,
            webScheme = null,
            usernameId = "u",
            passwordId = "p",
            otpId = null,
            fieldSet = SystemFillFieldSet.USERNAME_PASSWORD,
        )
        val service = KeeluneAutofillService()
        val datasets = requireNotNull(
            service.fillWithBackend(
                backend = StubBackend(
                    SystemFillQueryResponse.Candidates(
                        targetLabel = "com.example.app",
                        showAppSearch = true,
                        items = listOf(
                            SystemFillCandidateItem(
                                entryToken = "tok-display",
                                title = "IgnoredRawTitle",
                                username = "IgnoredRawUser",
                                primaryDisplay = "Rust Primary",
                                secondaryDisplay = "Rust Secondary",
                                hasTotp = false,
                                matchLevel = SystemFillMatchLevel.APP,
                                requiresConfirmation = false,
                            ),
                            SystemFillCandidateItem(
                                entryToken = "tok-fallback",
                                title = "ShouldNotReorder",
                                username = "ShouldNotUse",
                                primaryDisplay = null,
                                secondaryDisplay = null,
                                hasTotp = false,
                                matchLevel = SystemFillMatchLevel.APP,
                                requiresConfirmation = false,
                            ),
                        ),
                    ),
                ),
                parsed = parsed,
                nowMs = 10L,
                sink = RecordingAutofillSink(),
            ),
        )
        assertEquals(3, datasets.size)
        assertEquals("Rust Primary", datasets[0].title)
        assertEquals("Rust Secondary", datasets[0].subtitle)
        assertEquals("str-${R.string.autofill_entry_fallback}", datasets[1].title)
        assertEquals("", datasets[1].subtitle)
        assertEquals("str-${R.string.autofill_search_action}", datasets[2].title)

        // When showAppSearch=false and items empty, service returns null instead of forcing search dataset.
        val suppressed = service.fillWithBackend(
            backend = StubBackend(
                SystemFillQueryResponse.Candidates(
                    targetLabel = "",
                    showAppSearch = false,
                    items = emptyList(),
                ),
            ),
            parsed = parsed,
            nowMs = 20L,
            sink = RecordingAutofillSink(),
        )
        assertNull(suppressed)
    }

    @Test
    fun credentialProviderRecreationPreservesProcessWideRequestCodesAndUniqueIntentIdentity() {
        val candidatesResponse = SystemFillQueryResponse.Candidates(
            targetLabel = "login.example.invalid",
            showAppSearch = true,
            items = listOf(
                SystemFillCandidateItem(
                    entryToken = "cred-fast",
                    title = "Fast Cred",
                    username = "alice",
                    primaryDisplay = "Fast Cred",
                    secondaryDisplay = "alice",
                    hasTotp = false,
                    matchLevel = SystemFillMatchLevel.HOST,
                    requiresConfirmation = false,
                ),
                SystemFillCandidateItem(
                    entryToken = "cred-confirm",
                    title = "Confirm Cred",
                    username = "bob",
                    primaryDisplay = "Confirm Cred",
                    secondaryDisplay = "bob",
                    hasTotp = false,
                    matchLevel = SystemFillMatchLevel.MANUAL,
                    requiresConfirmation = true,
                ),
            ),
        )
        val expectedFlags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE

        // First service instance.
        val service1 = KeeluneCredentialProviderService()
        val lockedSink1 = RecordingCredentialSink()
        assertTrue(
            service1.processBeginGetCredentialWithBackend(
                backend = StubBackend(SystemFillQueryResponse.Locked(hasTargetVault = true)),
                appId = "com.android.chrome",
                originResolver = { "https://login.example.invalid" },
                nowMs = 10L,
                sink = lockedSink1,
            ),
        )
        assertEquals(1, lockedSink1.items.size)
        val lockedAuth = lockedSink1.items[0] as RecordedCredentialItem.AuthAction
        assertEquals(AutofillIntentContract.MODE_CREDENTIAL_AUTH, lockedAuth.spec.mode)
        assertEquals(AutofillActivity::class.java, lockedAuth.spec.targetActivity)
        assertTrue(lockedAuth.spec.requireUsernameAndPassword)

        val sink1 = RecordingCredentialSink()
        val backend1 = StubBackend(candidatesResponse)
        assertTrue(
            service1.processBeginGetCredentialWithBackend(
                backend = backend1,
                appId = "com.android.chrome",
                originResolver = { "https://login.example.invalid" },
                nowMs = 20L,
                sink = sink1,
            ),
        )
        assertEquals(1, backend1.queries.size)
        assertTrue(backend1.queries.single().requireUsernameAndPassword)
        assertEquals("https://login.example.invalid", backend1.queries.single().rawVerifiedOrigin)
        assertEquals(3, sink1.items.size)
        assertEquals(AutofillFastPathActivity::class.java, sink1.items[0].spec.targetActivity)
        assertEquals(AutofillActivity::class.java, sink1.items[1].spec.targetActivity)
        assertEquals(AutofillIntentContract.MODE_CREDENTIAL_AUTH, sink1.items[2].spec.mode)

        // Second recreated service instance: must not reset requestCodeSeq or reuse action/identifier.
        val service2 = KeeluneCredentialProviderService()
        val sink2 = RecordingCredentialSink()
        assertTrue(
            service2.processBeginGetCredentialWithBackend(
                backend = StubBackend(candidatesResponse),
                appId = "com.android.chrome",
                originResolver = { "https://login.example.invalid" },
                nowMs = 30L,
                sink = sink2,
            ),
        )

        val allSpecs = (lockedSink1.items + sink1.items + sink2.items).map { it.spec }
        assertEquals(allSpecs.size, allSpecs.map { it.requestCode }.toSet().size)
        assertEquals(allSpecs.size, allSpecs.map { it.identifier }.toSet().size)
        assertEquals(allSpecs.size, allSpecs.map { it.action }.toSet().size)
        assertTrue(allSpecs.all { !it.identifier.isNullOrEmpty() && !it.action.isNullOrEmpty() })
        assertTrue(allSpecs.all { it.flags == expectedFlags })
        assertTrue(allSpecs.all { it.requireUsernameAndPassword })
        assertTrue(allSpecs.all { it.appId == "com.android.chrome" })
        assertTrue(allSpecs.all { it.rawCallingOrigin == "https://login.example.invalid" })
        assertTrue(allSpecs.all { !it.toPendingMapFields().containsKey("webOriginVerifiedByOs") })
        assertTrue(allSpecs.all { !it.toPendingMapFields().containsKey("pendingRequiresConfirmation") })

        // Cross-check uniqueness across AutofillService, CredentialProviderService, and buildCredentialAuthResult.
        val autofillService = KeeluneAutofillService()
        val autofillDatasets = requireNotNull(
            autofillService.fillWithBackend(
                backend = StubBackend(candidatesResponse),
                parsed = ParsedAutofillForm(
                    appId = "com.example.app",
                    webDomain = null,
                    webScheme = null,
                    usernameId = "u",
                    passwordId = "p",
                    otpId = null,
                    fieldSet = SystemFillFieldSet.USERNAME_PASSWORD,
                ),
                nowMs = 40L,
                sink = RecordingAutofillSink(),
            ),
        )
        val authResultSpecs = mutableListOf<FillIntentSpec>()
        AutofillIntentContract.buildCredentialAuthResultWith(
            host = object : CredentialAuthHost {
                override fun hasPasswordOption(): Boolean = true
                override fun readSourceContext(): CredentialAuthSourceContext = CredentialAuthSourceContext(
                    appId = "com.android.chrome",
                    rawCallingOrigin = "https://login.example.invalid",
                    fieldSet = SystemFillFieldSet.USERNAME_PASSWORD.wire,
                    requireUsernameAndPassword = true,
                    targetLabel = "login.example.invalid",
                )
                override fun fallbackTitle(): String = "Fallback"
                override fun createCredentialAuthResult(
                    spec: FillIntentSpec,
                    entryTitle: String,
                    displayName: String?,
                ): Intent {
                    authResultSpecs += spec
                    return Intent()
                }
            },
            entryToken = "cred-confirm",
            title = "Confirm Cred",
            username = "bob",
            confirmationToken = "opaque-confirm-tok",
        )
        val crossSpecs = allSpecs + autofillDatasets.map { it.spec } + authResultSpecs
        assertEquals(crossSpecs.size, crossSpecs.map { it.requestCode }.toSet().size)
        assertEquals(crossSpecs.size, crossSpecs.map { it.identifier }.toSet().size)
        assertEquals(crossSpecs.size, crossSpecs.map { it.action }.toSet().size)
        assertFalse(authResultSpecs.single().toPendingMapFields().containsKey("confirmationToken"))
    }

    @Test
    fun credentialProviderPreservesRustDisplayOrderWithoutReorderingAndSuppressesSearchWhenEmptyTarget() {
        val candidatesResponse = SystemFillQueryResponse.Candidates(
            targetLabel = "login.example.invalid",
            showAppSearch = true,
            items = listOf(
                SystemFillCandidateItem(
                    entryToken = "cred-1",
                    title = "Example Portal",
                    username = "alice@example.invalid",
                    primaryDisplay = "Example Portal",
                    secondaryDisplay = "alice@example.invalid",
                    hasTotp = false,
                    matchLevel = SystemFillMatchLevel.HOST,
                    requiresConfirmation = false,
                ),
                SystemFillCandidateItem(
                    entryToken = "cred-fallback",
                    title = "",
                    username = "",
                    primaryDisplay = null,
                    secondaryDisplay = null,
                    hasTotp = false,
                    matchLevel = SystemFillMatchLevel.HOST,
                    requiresConfirmation = false,
                ),
            ),
        )
        val sink = RecordingCredentialSink()
        assertTrue(
            KeeluneCredentialProviderService().processBeginGetCredentialWithBackend(
                backend = StubBackend(candidatesResponse),
                appId = "com.android.chrome",
                originResolver = { "https://login.example.invalid" },
                nowMs = 10L,
                sink = sink,
            ),
        )
        val entry = sink.items[0] as RecordedCredentialItem.Entry
        assertEquals("Example Portal", entry.title)
        assertEquals("alice@example.invalid", entry.displayName)
        val fallbackEntry = sink.items[1] as RecordedCredentialItem.Entry
        assertEquals("str-${R.string.credential_entry_fallback_title}", fallbackEntry.title)
        assertNull(fallbackEntry.displayName)

        val suppressedSink = RecordingCredentialSink()
        assertTrue(
            KeeluneCredentialProviderService().processBeginGetCredentialWithBackend(
                backend = StubBackend(
                    SystemFillQueryResponse.Candidates(
                        targetLabel = "",
                        showAppSearch = false,
                        items = emptyList(),
                    ),
                ),
                appId = "a..b",
                originResolver = { null },
                nowMs = 20L,
                sink = suppressedSink,
            ),
        )
        assertTrue(
            "Search action must be omitted when Rust sets showAppSearch=false",
            suppressedSink.items.isEmpty(),
        )
    }

    @Test
    fun systemServicesExecuteQueriesOnBackgroundAndDeliverOsResultsOnMainPoster() {
        val queryThread = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "test-query-worker")
        }
        val mainThread = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "test-main-thread")
        }
        try {
            val afThread = AtomicReference<String?>()
            val afBuildThread = AtomicReference<String?>()
            val afDeliverThread = AtomicReference<String?>()
            val afDone = CountDownLatch(1)
            val afResult = AtomicReference<List<RecordedAutofillDataset>?>()
            val afParsed = ParsedAutofillForm(
                appId = "com.example.app",
                webDomain = null,
                webScheme = null,
                usernameId = "u",
                passwordId = "p",
                otpId = null,
                fieldSet = SystemFillFieldSet.USERNAME_PASSWORD,
            )
            val afBackend = object : SystemAutofillBackend by StubBackend(
                SystemFillQueryResponse.Locked(hasTargetVault = true),
            ) {
                override fun query(request: SystemFillQueryRequest, nowMs: Long): SystemFillQueryResponse {
                    afThread.set(Thread.currentThread().name)
                    return SystemFillQueryResponse.Locked(hasTargetVault = true)
                }
            }
            KeeluneAutofillService().executeFillRequestAsync(
                queryExecutor = queryThread,
                mainPoster = { r -> mainThread.execute(r) },
                prepareBackend = {},
                parseForm = { afParsed },
                backend = afBackend,
                nowMsProvider = { 10L },
                isCancelled = { false },
                sinkFactory = {
                    afBuildThread.set(Thread.currentThread().name)
                    RecordingAutofillSink()
                },
                deliver = { res ->
                    afDeliverThread.set(Thread.currentThread().name)
                    afResult.set(res)
                    afDone.countDown()
                },
            )
            assertTrue(afDone.await(2, TimeUnit.SECONDS))
            assertEquals("test-query-worker", afThread.get())
            assertEquals("test-main-thread", afBuildThread.get())
            assertEquals("test-main-thread", afDeliverThread.get())
            assertEquals(1, afResult.get()?.size)

            val credThread = AtomicReference<String?>()
            val credBuildThread = AtomicReference<String?>()
            val credDeliverThread = AtomicReference<String?>()
            val credDone = CountDownLatch(1)
            val credBackend = object : SystemAutofillBackend by StubBackend(
                SystemFillQueryResponse.Locked(hasTargetVault = false),
            ) {
                override fun query(request: SystemFillQueryRequest, nowMs: Long): SystemFillQueryResponse {
                    credThread.set(Thread.currentThread().name)
                    return SystemFillQueryResponse.Locked(hasTargetVault = false)
                }
            }
            KeeluneCredentialProviderService().executeBeginGetCredentialAsync(
                queryExecutor = queryThread,
                mainPoster = { r -> mainThread.execute(r) },
                prepareBackend = {},
                backend = credBackend,
                appId = "com.example.app",
                originResolver = { null },
                nowMsProvider = { 20L },
                isCancelled = { false },
                buildResponse = { _, _ ->
                    credBuildThread.set(Thread.currentThread().name)
                    "built-response"
                },
                deliver = {
                    credDeliverThread.set(Thread.currentThread().name)
                    credDone.countDown()
                },
            )
            assertTrue(credDone.await(2, TimeUnit.SECONDS))
            assertEquals("test-query-worker", credThread.get())
            assertEquals("test-main-thread", credBuildThread.get())
            assertEquals("test-main-thread", credDeliverThread.get())
        } finally {
            queryThread.shutdownNow()
            mainThread.shutdownNow()
        }
    }
}
