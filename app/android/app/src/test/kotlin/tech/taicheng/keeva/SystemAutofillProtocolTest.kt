package tech.taicheng.keeva

import android.content.Context
import android.content.ContextWrapper
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class SystemAutofillProtocolTest {
    @Test
    fun encodesQueryJsonWithRawCallingOriginAndCamelCaseFields() {
        val raw = SystemAutofillProtocol.encodeQueryJson(
            SystemFillQueryRequest(
                appId = "com.android.chrome",
                rawVerifiedOrigin = "https://LOGIN.example.invalid:443/",
                webDomain = null,
                webScheme = null,
                fieldSet = SystemFillFieldSet.USERNAME_PASSWORD,
                search = "alice",
                requireUsernameAndPassword = true,
            ),
        )
        val json = JSONObject(raw)
        assertEquals("com.android.chrome", json.getString("appId"))
        assertEquals("https://LOGIN.example.invalid:443/", json.getString("rawVerifiedOrigin"))
        assertTrue(json.isNull("webDomain"))
        assertTrue(json.isNull("webScheme"))
        assertFalse(json.has("webOriginVerifiedByOs"))
        assertEquals("usernamePassword", json.getString("fieldSet"))
        assertEquals("alice", json.getString("search"))
        assertTrue(json.getBoolean("requireUsernameAndPassword"))
    }

    @Test
    fun encodesAndDecodesClassifyAssistProtocol() {
        val rawRequest = SystemAutofillProtocol.encodeClassifyAssistJson(
            packageName = "com.android.chrome",
            nodes = listOf(
                RawAssistNode(
                    fieldHint = SystemFieldHint(
                        isPassword = false,
                        isEmail = true,
                        isNumeric = false,
                        isMultiline = false,
                        focusableInput = true,
                        autofillHints = listOf("username"),
                        htmlInputType = "email",
                    ),
                    htmlTag = "input",
                    htmlAutocomplete = "username",
                    webDomain = "example.invalid",
                    webScheme = "https",
                    isFocused = true,
                ),
            ),
        )
        val json = JSONObject(rawRequest)
        assertEquals("com.android.chrome", json.getString("packageName"))
        val nodes = json.getJSONArray("nodes")
        assertEquals(1, nodes.length())
        val node = nodes.getJSONObject(0)
        assertTrue(node.has("fieldHint"))
        assertFalse(node.has("autofillType"))
        assertFalse(node.has("inputType"))
        assertFalse(node.has("htmlType"))
        val fieldHint = node.getJSONObject("fieldHint")
        assertFalse(fieldHint.getBoolean("isPassword"))
        assertTrue(fieldHint.getBoolean("isEmail"))
        assertFalse(fieldHint.getBoolean("isNumeric"))
        assertFalse(fieldHint.getBoolean("isMultiline"))
        assertTrue(fieldHint.getBoolean("focusableInput"))
        assertEquals("username", fieldHint.getJSONArray("autofillHints").getString(0))
        assertEquals("email", fieldHint.getString("htmlInputType"))
        assertEquals("input", node.getString("htmlTag"))
        assertEquals("username", node.getString("htmlAutocomplete"))
        assertEquals("example.invalid", node.getString("webDomain"))
        assertEquals("https", node.getString("webScheme"))
        assertTrue(node.getBoolean("isFocused"))

        val classified = SystemAutofillProtocol.decodeClassifyAssistResponse(
            """{
                "status":"classified",
                "appId":"com.android.chrome",
                "webDomain":"example.invalid",
                "webScheme":"https",
                "usernameNode":0,
                "passwordNode":1,
                "otpNode":null,
                "fieldSet":"usernamePassword"
            }""",
        ) as SystemClassifyAssistResponse.Classified
        assertEquals("com.android.chrome", classified.appId)
        assertEquals("example.invalid", classified.webDomain)
        assertEquals("https", classified.webScheme)
        assertEquals(0, classified.usernameNode)
        assertEquals(1, classified.passwordNode)
        assertNull(classified.otpNode)
        assertEquals(SystemFillFieldSet.USERNAME_PASSWORD, classified.fieldSet)

        assertEquals(
            SystemClassifyAssistResponse.None,
            SystemAutofillProtocol.decodeClassifyAssistResponse("""{"status":"none"}"""),
        )
        assertEquals(
            SystemClassifyAssistResponse.InvalidRequest,
            SystemAutofillProtocol.decodeClassifyAssistResponse("{broken"),
        )
    }

    @Test
    fun encodesClassifyAssistWithNestedFieldHintAndWithoutLegacyBitmasks() {
        val snapshot = AutofillNodeSnapshot.fromSdkFacts(
            id = "user-1",
            autofillType = 1,
            autofillHints = listOf("username"),
            htmlTag = "input",
            htmlInputType = "email",
            htmlAutocomplete = "username",
            webDomain = "example.invalid",
            webScheme = "https",
            inputType = 0x21,
            isFocused = true,
        )
        val rawRequest = SystemAutofillProtocol.encodeClassifyAssistJson(
            packageName = "com.android.chrome",
            nodes = listOf(snapshot.toRawNode()),
        )
        val node = JSONObject(rawRequest).getJSONArray("nodes").getJSONObject(0)
        assertTrue("Expected nested fieldHint object", node.has("fieldHint"))
        assertFalse("Legacy autofillType must not be emitted", node.has("autofillType"))
        assertFalse("Legacy inputType must not be emitted", node.has("inputType"))
        assertFalse("Legacy htmlType must not be emitted", node.has("htmlType"))
        val fieldHint = node.getJSONObject("fieldHint")
        assertFalse(fieldHint.getBoolean("isPassword"))
        assertTrue(fieldHint.getBoolean("isEmail"))
        assertFalse(fieldHint.getBoolean("isNumeric"))
        assertFalse(fieldHint.getBoolean("isMultiline"))
        assertTrue(fieldHint.getBoolean("focusableInput"))
        assertEquals("username", fieldHint.getJSONArray("autofillHints").getString(0))
        assertEquals("email", fieldHint.getString("htmlInputType"))
        assertEquals("input", node.getString("htmlTag"))
        assertEquals("username", node.getString("htmlAutocomplete"))
        assertEquals("example.invalid", node.getString("webDomain"))
        assertEquals("https", node.getString("webScheme"))
        assertTrue(node.getBoolean("isFocused"))
    }

    @Test
    fun decodesLockedAndCandidateResponsesWithDisplayFieldsAndShowAppSearch() {
        val locked = SystemAutofillProtocol.decodeQueryResponse(
            """{"status":"locked","hasTargetVault":true}""",
        )
        assertEquals(SystemFillQueryResponse.Locked(hasTargetVault = true), locked)

        val candidates = SystemAutofillProtocol.decodeQueryResponse(
            """{
                "status":"candidates",
                "targetLabel":"example.invalid",
                "showAppSearch":true,
                "items":[
                    {
                        "entryToken":"tok-1",
                        "title":"Synthetic Example",
                        "username":"alice",
                        "primaryDisplay":"Synthetic Primary",
                        "secondaryDisplay":"Synthetic Secondary",
                        "hasTotp":true,
                        "matchLevel":"host",
                        "requiresConfirmation":false
                    },
                    {
                        "entryToken":"tok-2",
                        "title":"",
                        "username":"",
                        "primaryDisplay":null,
                        "secondaryDisplay":null,
                        "hasTotp":false,
                        "matchLevel":"manual",
                        "requiresConfirmation":true
                    }
                ]
            }""",
        )
        assertEquals(
            SystemFillQueryResponse.Candidates(
                targetLabel = "example.invalid",
                showAppSearch = true,
                items = listOf(
                    SystemFillCandidateItem(
                        entryToken = "tok-1",
                        title = "Synthetic Example",
                        username = "alice",
                        primaryDisplay = "Synthetic Primary",
                        secondaryDisplay = "Synthetic Secondary",
                        hasTotp = true,
                        matchLevel = SystemFillMatchLevel.HOST,
                        requiresConfirmation = false,
                    ),
                    SystemFillCandidateItem(
                        entryToken = "tok-2",
                        title = "",
                        username = "",
                        primaryDisplay = null,
                        secondaryDisplay = null,
                        hasTotp = false,
                        matchLevel = SystemFillMatchLevel.MANUAL,
                        requiresConfirmation = true,
                    ),
                ),
            ),
            candidates,
        )

        val suppressed = SystemAutofillProtocol.decodeQueryResponse(
            """{"status":"candidates","targetLabel":"","showAppSearch":false,"items":[]}""",
        ) as SystemFillQueryResponse.Candidates
        assertFalse(suppressed.showAppSearch)
    }

    @Test
    fun decodesConfirmAndReleaseStatusesAndHandlesMalformedJson() {
        assertEquals(
            SystemFillConfirmResponse.Confirmed("confirm-tok-1"),
            SystemAutofillProtocol.decodeConfirmResponse(
                """{"status":"confirmed","confirmationToken":"confirm-tok-1"}""",
            ),
        )
        assertEquals(
            SystemFillConfirmResponse.Unavailable,
            SystemAutofillProtocol.decodeConfirmResponse("""{"status":"confirmed","confirmationToken":""}"""),
        )
        assertEquals(
            SystemFillConfirmResponse.NeedsConfirmation("other.invalid", "Synthetic"),
            SystemAutofillProtocol.decodeConfirmResponse(
                """{"status":"needsConfirmation","targetLabel":"other.invalid","entryTitle":"Synthetic"}""",
            ),
        )
        assertEquals(
            SystemFillConfirmResponse.Locked,
            SystemAutofillProtocol.decodeConfirmResponse("""{"status":"locked"}"""),
        )
        assertEquals(
            SystemFillConfirmResponse.InvalidToken,
            SystemAutofillProtocol.decodeConfirmResponse("""{"status":"invalidToken"}"""),
        )
        assertEquals(
            SystemFillConfirmResponse.Expired,
            SystemAutofillProtocol.decodeConfirmResponse("""{"status":"expired"}"""),
        )
        assertEquals(
            SystemFillConfirmResponse.Unavailable,
            SystemAutofillProtocol.decodeConfirmResponse("{broken"),
        )

        val released = SystemAutofillProtocol.decodeReleaseResponse(
            """{"status":"released","username":"alice","password":null,"totp":"123456"}""",
        ) as SystemFillReleaseResponse.Released
        assertEquals("alice", released.username)
        assertNull(released.password)
        assertEquals("123456", released.totp)

        assertEquals(
            SystemFillReleaseResponse.NeedsConfirmation(
                targetLabel = "other.invalid",
                entryTitle = "Synthetic Example",
            ),
            SystemAutofillProtocol.decodeReleaseResponse(
                """{"status":"needsConfirmation","targetLabel":"other.invalid","entryTitle":"Synthetic Example"}""",
            ),
        )
        assertEquals(
            SystemFillReleaseResponse.Locked,
            SystemAutofillProtocol.decodeReleaseResponse("""{"status":"locked"}"""),
        )
        assertEquals(
            SystemFillReleaseResponse.InvalidToken,
            SystemAutofillProtocol.decodeReleaseResponse("""{"status":"invalidToken"}"""),
        )
        assertEquals(
            SystemFillReleaseResponse.Expired,
            SystemAutofillProtocol.decodeReleaseResponse("""{"status":"expired"}"""),
        )
        assertEquals(
            SystemFillReleaseResponse.Unavailable,
            SystemAutofillProtocol.decodeReleaseResponse("{broken"),
        )
        assertEquals(
            SystemFillQueryResponse.InvalidRequest,
            SystemAutofillProtocol.decodeQueryResponse("{broken"),
        )
    }

    @Test
    fun nativeLibraryLoaderPreloadsOffCallerThreadIdempotentlyAndFirstNativeCallAwaits() {
        val initThread = Executors.newSingleThreadExecutor()
        val workerThread = Executors.newSingleThreadExecutor()
        try {
            val loadCount = AtomicInteger(0)
            val tlsCount = AtomicInteger(0)
            val loadStarted = CountDownLatch(1)
            val allowLoadFinish = CountDownLatch(1)
            val loader = NativeLibraryLoader(
                loadLibrary = {
                    loadCount.incrementAndGet()
                    loadStarted.countDown()
                    assertTrue(allowLoadFinish.await(2, TimeUnit.SECONDS))
                },
                initTls = {
                    tlsCount.incrementAndGet()
                },
                executor = initThread,
            )
            val context: Context = object : ContextWrapper(null) {
                override fun getApplicationContext(): Context = this
            }

            val future1 = loader.preloadAsync(context)
            val future2 = loader.preloadAsync(context)
            assertTrue(loadStarted.await(2, TimeUnit.SECONDS))
            assertFalse(future1.isDone)

            val nativeCallFinished = CountDownLatch(1)
            workerThread.execute {
                loader.ensureLoaded()
                assertEquals(1, loadCount.get())
                assertEquals(1, tlsCount.get())
                nativeCallFinished.countDown()
            }
            assertFalse(nativeCallFinished.await(40, TimeUnit.MILLISECONDS))

            allowLoadFinish.countDown()
            future1.get(2, TimeUnit.SECONDS)
            future2.get(2, TimeUnit.SECONDS)
            assertTrue(nativeCallFinished.await(2, TimeUnit.SECONDS))

            loader.preloadAsync(context).get(2, TimeUnit.SECONDS)
            loader.ensureLoaded(context)
            assertEquals(1, loadCount.get())
            assertEquals(1, tlsCount.get())
        } finally {
            initThread.shutdownNow()
            workerThread.shutdownNow()
        }
    }

    @Test
    fun fillExecutorHasHigherPriorityThanQueryExecutorAndIsNotHeadOfLineBlocked() {
        val queryStarted = CountDownLatch(1)
        val releaseQuery = CountDownLatch(1)
        val fillFinished = CountDownLatch(1)
        var queryPriority = 0
        var fillPriority = 0

        SystemAutofillNative.queryExecutor.execute {
            queryPriority = Thread.currentThread().priority
            queryStarted.countDown()
            releaseQuery.await(2, TimeUnit.SECONDS)
        }
        assertTrue(queryStarted.await(2, TimeUnit.SECONDS))

        SystemAutofillNative.fillExecutor.execute {
            fillPriority = Thread.currentThread().priority
            fillFinished.countDown()
        }
        assertTrue(
            "fillExecutor must complete while queryExecutor is blocked",
            fillFinished.await(2, TimeUnit.SECONDS),
        )
        releaseQuery.countDown()
        assertTrue(fillPriority > queryPriority)
    }

    @Test
    fun systemAutofillNativeDeclaresExactJniSignatures() {
        val cls = SystemAutofillNative::class.java
        assertEquals(
            Void.TYPE,
            cls.getDeclaredMethod("nativeInitTlsVerifier", Context::class.java).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod("nativePrivilegedBrowserAllowlist").returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod("nativeClassifyAssist", String::class.java).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod("nativeQuery", String::class.java, Long::class.javaPrimitiveType).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod("nativeConfirm", String::class.java, Long::class.javaPrimitiveType).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod(
                "nativeRelease",
                String::class.java,
                String::class.java,
                Long::class.javaPrimitiveType,
            ).returnType,
        )
        assertEquals(
            Void.TYPE,
            cls.getDeclaredMethod("nativeClear").returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod(
                "nativePasskeyQueryAssert",
                String::class.java,
                Long::class.javaPrimitiveType,
            ).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod(
                "nativePasskeyConfirmAssert",
                String::class.java,
                Long::class.javaPrimitiveType,
            ).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod(
                "nativePasskeySignAssert",
                String::class.java,
                String::class.java,
                Long::class.javaPrimitiveType,
            ).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod(
                "nativePasskeyBeginCreateStatus",
                String::class.java,
                Long::class.javaPrimitiveType,
            ).returnType,
        )
        assertEquals(
            String::class.java,
            cls.getDeclaredMethod(
                "nativePasskeyTakeCreateResponse",
                String::class.java,
                Long::class.javaPrimitiveType,
            ).returnType,
        )
        assertEquals(
            Void.TYPE,
            cls.getDeclaredMethod("nativePasskeyClear").returnType,
        )
        assertEquals(
            Boolean::class.javaPrimitiveType,
            cls.getDeclaredMethod(
                "nativeProbeLumaQrPresence",
                ByteArray::class.java,
                Int::class.javaPrimitiveType,
                Int::class.javaPrimitiveType,
                Int::class.javaPrimitiveType,
            ).returnType,
        )
    }
}
