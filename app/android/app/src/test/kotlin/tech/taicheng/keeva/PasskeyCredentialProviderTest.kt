package tech.taicheng.keeva

import androidx.credentials.exceptions.CreateCredentialUnsupportedException
import androidx.credentials.exceptions.domerrors.ConstraintError
import androidx.credentials.exceptions.domerrors.InvalidStateError
import androidx.credentials.exceptions.domerrors.NotAllowedError
import androidx.credentials.exceptions.domerrors.NotSupportedError
import androidx.credentials.exceptions.publickeycredential.CreatePublicKeyCredentialDomException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PasskeyCredentialProviderTest {
    private class StubAllowlistBackend(
        private val allowlist: String = """{"apps":[]}""",
    ) : SystemAutofillBackend {
        override fun privilegedBrowserAllowlist(): String = allowlist
        override fun classifyAssist(packageName: String, nodes: List<RawAssistNode>) =
            SystemClassifyAssistResponse.None
        override fun query(request: SystemFillQueryRequest, nowMs: Long) =
            SystemFillQueryResponse.InvalidRequest
        override fun confirm(entryToken: String, nowMs: Long) =
            SystemFillConfirmResponse.InvalidToken
        override fun release(entryToken: String, confirmationToken: String?, nowMs: Long) =
            SystemFillReleaseResponse.Unavailable
        override fun clear() = Unit
    }

    private class StubPasskeyBackend(
        var queryResult: PasskeyQueryAssertResponse = PasskeyQueryAssertResponse.Locked(true),
        var createStatus: PasskeyBeginCreateResponse = PasskeyBeginCreateResponse.Ready(
            rpId = "example.invalid",
            username = "alice@example.invalid",
            userDisplayName = "Alice",
        ),
    ) : PasskeyBackend {
        val lastQueryRequests = mutableListOf<PasskeyBridgeRequest>()
        val lastCreateRequests = mutableListOf<PasskeyBridgeRequest>()

        override fun passkeyQueryAssert(
            request: PasskeyBridgeRequest,
            nowMs: Long,
        ): PasskeyQueryAssertResponse {
            lastQueryRequests += request
            return queryResult
        }

        override fun passkeyConfirmAssert(token: String, nowMs: Long) =
            PasskeyConfirmAssertResponse.Error("locked")

        override fun passkeySignAssert(
            token: String,
            confirmationToken: String?,
            nowMs: Long,
        ) = PasskeySignAssertResponse.Error("locked")

        override fun passkeyBeginCreateStatus(
            request: PasskeyBridgeRequest,
            nowMs: Long,
        ): PasskeyBeginCreateResponse {
            lastCreateRequests += request
            return createStatus
        }

        override fun passkeyTakeCreateResponse(sessionId: String, nowMs: Long) =
            PasskeyTakeCreateResponse.Error("locked")

        override fun passkeyClear() = Unit
    }

    @Test
    fun protocolEncodesRequestAndDecodesAllResponseVariants() {
        val encoded = PasskeyProtocol.encodeRequestJson(
            PasskeyBridgeRequest(
                requestJson = """{"rpId":"example.invalid"}""",
                clientDataHashB64 = "abc",
                appId = "com.android.chrome",
                rawVerifiedOrigin = "https://login.example.invalid",
            ),
        )
        val json = JSONObject(encoded)
        assertEquals("""{"rpId":"example.invalid"}""", json.getString("requestJson"))
        assertEquals("abc", json.getString("clientDataHashB64"))
        assertEquals("com.android.chrome", json.getString("appId"))
        assertEquals("https://login.example.invalid", json.getString("rawVerifiedOrigin"))

        val candidates = PasskeyProtocol.decodeQueryAssertResponse(
            """{
                "status":"candidates",
                "rpId":"example.invalid",
                "originLabel":"https://login.example.invalid",
                "appId":"com.android.chrome",
                "originVerifiedByBrowser":true,
                "items":[{
                    "token":"tok-1",
                    "entryTitle":"Example",
                    "rpId":"example.invalid",
                    "username":"alice",
                    "userDisplayName":"Alice",
                    "credentialId":"cred-1",
                    "requiresConfirmation":false
                }]
            }""",
        ) as PasskeyQueryAssertResponse.Candidates
        assertEquals(1, candidates.items.size)
        assertEquals("tok-1", candidates.items[0].token)
        assertEquals(false, candidates.items[0].requiresConfirmation)

        assertTrue(PasskeyProtocol.decodeQueryAssertResponse("{broken") is PasskeyQueryAssertResponse.Error)
        assertEquals(
            PasskeyConfirmAssertResponse.Confirmed("confirm-1"),
            PasskeyProtocol.decodeConfirmAssertResponse(
                """{"status":"confirmed","confirmationToken":"confirm-1"}""",
            ),
        )
        assertEquals(
            PasskeyConfirmAssertResponse.Error("unavailable"),
            PasskeyProtocol.decodeConfirmAssertResponse("""{"status":"confirmed","confirmationToken":""}"""),
        )
        assertEquals(
            PasskeySignAssertResponse.Signed("""{"id":"1"}"""),
            PasskeyProtocol.decodeSignAssertResponse(
                """{"status":"signed","authenticationResponseJson":"{\"id\":\"1\"}"}""",
            ),
        )
        assertEquals(
            PasskeySignAssertResponse.NeedsConfirmation("example.invalid", "com.example.app", "Ex", "alice"),
            PasskeyProtocol.decodeSignAssertResponse(
                """{"status":"needsConfirmation","rpId":"example.invalid","appId":"com.example.app","entryTitle":"Ex","username":"alice"}""",
            ),
        )
        assertEquals(
            PasskeyTakeCreateResponse.Ready("""{"id":"2"}"""),
            PasskeyProtocol.decodeTakeCreateResponse(
                """{"status":"ready","registrationResponseJson":"{\"id\":\"2\"}"}""",
            ),
        )
        assertEquals(
            PasskeyTakeCreateResponse.Error("unavailable"),
            PasskeyProtocol.decodeTakeCreateResponse("""{"status":"ready","registrationResponseJson":""}"""),
        )
        assertEquals(
            PasskeyBeginCreateResponse.Blocked("readOnly"),
            PasskeyProtocol.decodeBeginCreateResponse("""{"status":"blocked","reason":"readOnly"}"""),
        )
    }

    @Test
    fun beginCreateExceptionsMapToExpectedAndroidXTypes() {
        val str: (Int) -> String = { "msg-$it" }
        val unsupported = PasskeyProtocol.mapBeginCreateException("unsupportedAlgorithm", false, str)
        assertTrue(unsupported is CreatePublicKeyCredentialDomException)
        assertTrue((unsupported as CreatePublicKeyCredentialDomException).domError is NotSupportedError)

        val excluded = PasskeyProtocol.mapBeginCreateException("excludedCredential", true, str)
        assertTrue(excluded is CreatePublicKeyCredentialDomException)
        assertTrue((excluded as CreatePublicKeyCredentialDomException).domError is InvalidStateError)

        val invalid = PasskeyProtocol.mapBeginCreateException("rpIdMismatch", false, str)
        assertTrue(invalid is CreatePublicKeyCredentialDomException)
        assertTrue((invalid as CreatePublicKeyCredentialDomException).domError is NotAllowedError)

        val readOnly = PasskeyProtocol.mapBeginCreateException("readOnly", true, str)
        assertTrue(readOnly is CreateCredentialUnsupportedException)

        val offline = PasskeyProtocol.mapBeginCreateException("offlineCache", true, str)
        assertTrue(offline is CreateCredentialUnsupportedException)

        val blocked = PasskeyProtocol.mapBeginCreateException("draftActive", true, str)
        assertTrue(blocked is CreatePublicKeyCredentialDomException)
        assertTrue((blocked as CreatePublicKeyCredentialDomException).domError is ConstraintError)
    }

    @Test
    fun beginGetPasskeyRoutesBrowserToFastPathNativeToActivityAndLockedToAuth() {
        val service = KeevaCredentialProviderService()
        val authActions = mutableListOf<FillIntentSpec>()
        val entries = mutableListOf<Pair<String, FillIntentSpec>>()
        val sink = object : CredentialResponseSink {
            override fun string(resId: Int): String = "str-$resId"
            override fun addAuthenticationAction(title: String, intentSpec: FillIntentSpec) {
                authActions += intentSpec
            }
            override fun addPasswordEntry(title: String, displayName: String?, intentSpec: FillIntentSpec) = Unit
            override fun addPasskeyEntry(username: String, displayName: String?, intentSpec: FillIntentSpec) {
                entries += username to intentSpec
            }
        }

        service.processBeginGetPasskeyWithBackend(
            allowlistBackend = StubAllowlistBackend(),
            passkeyBackend = StubPasskeyBackend(PasskeyQueryAssertResponse.Locked(hasTargetVault = true)),
            requestJson = """{"rpId":"example.invalid"}""",
            clientDataHashB64 = null,
            appId = "com.android.chrome",
            originResolver = { "https://login.example.invalid" },
            apkCertSha256B64 = "ignored-for-browser",
            nowMs = 10L,
            sink = sink,
        )
        assertEquals(1, authActions.size)
        assertEquals(AutofillIntentContract.MODE_PASSKEY_AUTH, authActions[0].mode)
        assertEquals(AutofillActivity::class.java, authActions[0].targetActivity)

        val backend = StubPasskeyBackend(
            PasskeyQueryAssertResponse.Candidates(
                rpId = "example.invalid",
                originLabel = "https://login.example.invalid",
                appId = "com.android.chrome",
                originVerifiedByBrowser = true,
                items = listOf(
                    PasskeyAssertCandidateItem("t-fast", "Ex", "example.invalid", "alice", null, "c1", false),
                    PasskeyAssertCandidateItem("t-conf", "App", "example.invalid", "bob", null, "c2", true),
                ),
            ),
        )
        service.processBeginGetPasskeyWithBackend(
            allowlistBackend = StubAllowlistBackend(),
            passkeyBackend = backend,
            requestJson = """{"rpId":"example.invalid"}""",
            clientDataHashB64 = "hash-b64",
            appId = "com.android.chrome",
            originResolver = { "https://login.example.invalid" },
            apkCertSha256B64 = "should-not-pass",
            nowMs = 20L,
            sink = sink,
        )
        assertNull(backend.lastQueryRequests.single().apkCertSha256B64)
        assertEquals(2, entries.size)
        assertEquals(AutofillFastPathActivity::class.java, entries[0].second.targetActivity)
        assertEquals(AutofillActivity::class.java, entries[1].second.targetActivity)
        assertEquals(AutofillIntentContract.MODE_PASSKEY_ASSERT, entries[0].second.mode)
        assertEquals("t-fast", entries[0].second.entryToken)
    }

    @Test
    fun beginCreatePasskeyEmitsCreateEntryWhenReadyOrLockedAndExceptionWhenBlocked() {
        val service = KeevaCredentialProviderService()
        val created = mutableListOf<Triple<String, String?, FillIntentSpec>>()
        val sink = object : CreateCredentialResponseSink {
            override fun string(resId: Int): String = "str-$resId"
            override fun addCreateEntry(
                accountName: String,
                description: String?,
                intentSpec: FillIntentSpec,
            ) {
                created += Triple(accountName, description, intentSpec)
            }
        }

        val readyErr = service.processBeginCreatePasskeyWithBackend(
            allowlistBackend = StubAllowlistBackend(),
            passkeyBackend = StubPasskeyBackend(
                createStatus = PasskeyBeginCreateResponse.Ready("example.invalid", "alice", "Alice"),
            ),
            requestJson = """{"rp":{"id":"example.invalid"}}""",
            clientDataHashB64 = null,
            appId = "com.example.app",
            originResolver = { null },
            apkCertSha256B64 = "cert-sha",
            nowMs = 1L,
            sink = sink,
        )
        assertNull(readyErr)
        assertEquals(1, created.size)
        assertEquals("alice", created[0].first)
        assertEquals(AutofillIntentContract.MODE_PASSKEY_CREATE, created[0].third.mode)
        assertEquals("cert-sha", created[0].third.passkeyApkCertSha256B64)

        val lockedErr = service.processBeginCreatePasskeyWithBackend(
            allowlistBackend = StubAllowlistBackend(),
            passkeyBackend = StubPasskeyBackend(
                createStatus = PasskeyBeginCreateResponse.Locked(true, "example.invalid", "alice"),
            ),
            requestJson = """{"rp":{"id":"example.invalid"}}""",
            clientDataHashB64 = null,
            appId = "com.example.app",
            originResolver = { null },
            apkCertSha256B64 = "cert-sha",
            nowMs = 2L,
            sink = sink,
        )
        assertNull(lockedErr)
        assertEquals(2, created.size)

        val blockedErr = service.processBeginCreatePasskeyWithBackend(
            allowlistBackend = StubAllowlistBackend(),
            passkeyBackend = StubPasskeyBackend(
                createStatus = PasskeyBeginCreateResponse.Blocked("readOnly"),
            ),
            requestJson = """{"rp":{"id":"example.invalid"}}""",
            clientDataHashB64 = null,
            appId = "com.example.app",
            originResolver = { null },
            apkCertSha256B64 = "cert-sha",
            nowMs = 3L,
            sink = sink,
        )
        assertNotNull(blockedErr)
        assertTrue(blockedErr is CreateCredentialUnsupportedException)
    }

    @Test
    fun bridgeDispatchesPasskeyMethods() {
        var assertCalled = 0
        var createCalled = 0
        var failError: String? = null
        val session = object : SystemFillSessionPort {
            override fun pendingRequest(): Map<String, Any?>? = null
            override fun completeFill(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) = callback(null)
            override fun cancelFill() = Unit
            override fun completePasskeyAssert(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) {
                assertCalled++
                callback(mapOf("status" to "done"))
            }
            override fun completePasskeyCreate(args: Map<*, *>?, callback: (Map<String, Any?>?) -> Unit) {
                createCalled++
                callback(mapOf("status" to "done"))
            }
            override fun failPasskeyRequest(args: Map<*, *>?) {
                failError = args?.get("error") as? String
            }
        }
        val settings = object : SystemFillSettingsPort {
            override fun status() = SystemFillStatusSnapshot(autofillEnabled = true)
            override fun openSystemSettings() = true
        }
        val handler = SystemFillBridgeHandler(settingsPort = settings, sessionPort = session)
        assertEquals(
            DispatchResult.Success(mapOf("status" to "done")),
            handler.dispatch("completePasskeyAssert", mapOf("entryToken" to "t")),
        )
        assertEquals(
            DispatchResult.Success(mapOf("status" to "done")),
            handler.dispatch("completePasskeyCreate", mapOf("sessionId" to "s")),
        )
        assertEquals(
            DispatchResult.Success(null),
            handler.dispatch("failPasskeyRequest", mapOf("error" to "notAllowed")),
        )
        assertEquals(1, assertCalled)
        assertEquals(1, createCalled)
        assertEquals("notAllowed", failError)
    }
}
