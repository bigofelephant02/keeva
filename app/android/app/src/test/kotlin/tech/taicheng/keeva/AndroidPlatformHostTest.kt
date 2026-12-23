package tech.taicheng.keeva

import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.lang.reflect.Modifier
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidPlatformHostTest {
    private data class RecordedCompletion(
        val opId: Long,
        val status: Int,
        val payload: ByteArray?,
        val sysDomain: String?,
        val sysCode: Int,
    )

    private class TestHarness(
        var activeActivity: Boolean = true,
        var mediaActivity: Boolean = true,
        var filePort: FilePort = FakeFilePort(),
        var storePort: SecureStorePort = FakeSecureStorePort(),
        var clipboardPort: ClipboardPort = FakeClipboardPort(),
        var urlPort: ExternalUrlPort = FakeExternalUrlPort(),
        var imagePort: ImageCapturePort = FakeImageCapturePort(),
        var webAuth: WebAuthPort? = null,
    ) {
        val completions = mutableListOf<RecordedCompletion>()
        val events = mutableListOf<Int>()
        var wakeCount = 0

        val host = AndroidPlatformHost(
            supportDirectoryProvider = { "/data/user/0/tech.taicheng.keeva/no_backup" },
            filePort = filePort,
            secureStorePort = storePort,
            clipboardPort = clipboardPort,
            externalUrlPort = urlPort,
            imageCapturePort = imagePort,
            webAuthProvider = { webAuth },
            hasActiveActivity = { activeActivity },
            hasMediaActivity = { mediaActivity },
            mainPoster = { runnable -> runnable.run() },
            opCompleter = { opId, status, payload, sysDomain, sysCode ->
                completions += RecordedCompletion(
                    opId = opId,
                    status = status,
                    payload = payload?.copyOf(),
                    sysDomain = sysDomain,
                    sysCode = sysCode,
                )
            },
            eventReporter = { events += it },
            wakeReporter = { wakeCount++ },
        )

        fun dispatch(opId: Long, method: String, arg: String = "{}", bytes: ByteArray? = null): RecordedCompletion {
            val before = completions.size
            host.dispatchOp(opId, method, arg, bytes)
            assertEquals("Expected single completion for $method", before + 1, completions.size)
            return completions.last()
        }
    }

    private open class FakeFilePort : FilePort {
        val released = mutableListOf<String>()
        val discarded = mutableListOf<String>()

        override fun pickOpenFile(
            extensions: List<String>,
            callback: (Result<Map<String, Any?>?>) -> Unit,
        ) = callback(
            Result.success(
                mapOf(
                    "reference" to "content://doc/1",
                    "displayName" to "vault.kdbx",
                    "directory" to null,
                    "writable" to true,
                ),
            ),
        )

        override fun pickSaveFile(
            suggestedName: String,
            extensions: List<String>,
            callback: (Result<Map<String, Any?>?>) -> Unit,
        ) = callback(
            Result.success(
                mapOf(
                    "token" to "grant-1",
                    "displayName" to suggestedName,
                    "directory" to null,
                    "destinationIdentity" to mapOf("scope" to "auth", "value" to "doc:1:2"),
                ),
            ),
        )

        override fun releaseReference(reference: String, callback: (Result<Unit>) -> Unit) {
            released += reference
            callback(Result.success(Unit))
        }

        override fun readFile(
            reference: String,
            maxBytes: Long,
            callback: (Result<Map<String, Any?>>) -> Unit,
        ) = callback(
            Result.success(
                mapOf(
                    "bytes" to byteArrayOf(10, 20, 30, 40),
                    "identity" to mapOf("scope" to "auth", "value" to "doc-id"),
                    "writable" to false,
                ),
            ),
        )

        override fun atomicReplace(
            reference: String,
            bytes: ByteArray,
            callback: (Result<Map<String, Any>?>) -> Unit,
        ) {
            bytes.fill(0)
            callback(Result.success(mapOf("scope" to "auth", "value" to "doc-new")))
        }

        override fun writeNewFile(
            grant: String,
            bytes: ByteArray,
            callback: (Result<Map<String, Any?>>) -> Unit,
        ) {
            bytes.fill(0)
            callback(
                Result.success(
                    mapOf(
                        "reference" to "content://doc/2",
                        "displayName" to "created.kdbx",
                        "directory" to null,
                        "identity" to mapOf("scope" to "auth", "value" to "created-id"),
                    ),
                ),
            )
        }

        override fun discardSaveGrant(grant: String, callback: (Result<Unit>) -> Unit) {
            discarded += grant
            callback(Result.success(Unit))
        }
    }

    private open class FakeSecureStorePort : SecureStorePort {
        val puts = mutableListOf<Triple<String, String, String>>()
        val gets = mutableListOf<Triple<String, String, Boolean>>()
        val deleted = mutableListOf<String>()

        override fun put(
            account: String,
            bytes: ByteArray,
            policy: String,
            prompt: String,
            callback: (Result<Unit>) -> Unit,
        ) {
            puts += Triple(account, policy, prompt)
            bytes.fill(0)
            callback(Result.success(Unit))
        }

        override fun get(
            account: String,
            prompt: String,
            interactive: Boolean,
            callback: (Result<ByteArray>) -> Unit,
        ) {
            gets += Triple(account, prompt, interactive)
            callback(Result.success("secret-bytes".encodeToByteArray()))
        }

        override fun delete(account: String, callback: (Result<Unit>) -> Unit) {
            deleted += account
            callback(Result.success(Unit))
        }

        override fun list(callback: (Result<List<String>>) -> Unit) =
            callback(Result.success(listOf("acct-1", "acct-2")))

        override fun biometricCapability(callback: (Result<String>) -> Unit) =
            callback(Result.success("fingerprint"))
    }

    private class FakeClipboardPort : ClipboardPort {
        var lastText: String? = null
        var lastConcealed: Boolean? = null

        override fun write(text: String, concealed: Boolean): String {
            lastText = text
            lastConcealed = concealed
            return "tok-123"
        }

        override fun clearIfToken(token: String): ClipboardClearResult = when (token) {
            "tok-123" -> ClipboardClearResult.CLEARED
            "stale" -> ClipboardClearResult.OWNER_CHANGED
            "throw" -> throw SecurityException("background")
            else -> ClipboardClearResult.FAILED
        }
    }

    private class FakeExternalUrlPort : ExternalUrlPort {
        var lastUrl: String? = null
        override fun open(url: String): Boolean {
            lastUrl = url
            return url.startsWith("https://")
        }
    }

    private class FakeImageCapturePort : ImageCapturePort {
        override fun pickPhotoImage(
            maxEdgePx: Int,
            maxBytes: Long,
            callback: (Result<ByteArray>) -> Unit,
        ) = callback(Result.success(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47)))

        override fun captureCameraImage(
            maxEdgePx: Int,
            maxBytes: Long,
            callback: (Result<ByteArray>) -> Unit,
        ) = callback(Result.failure(ImageReadException("permissionDenied")))

        override fun clipboardReadImage(
            maxEdgePx: Int,
            maxBytes: Long,
            callback: (Result<ByteArray>) -> Unit,
        ) = callback(Result.failure(ImageReadException("empty")))
    }

    @Test
    fun jniStaticSignaturesAndCallbacksMatchRustContract() {
        val cls = AndroidPlatformHost::class.java
        val init = cls.getDeclaredMethod(
            "nativeInitRuntime",
            AndroidPlatformHost::class.java,
            String::class.java,
            String::class.java,
        )
        assertTrue(Modifier.isStatic(init.modifiers))
        assertEquals(Boolean::class.javaPrimitiveType, init.returnType)

        val shutdown = cls.getDeclaredMethod("nativeShutdown")
        assertTrue(Modifier.isStatic(shutdown.modifiers))
        assertEquals(Void.TYPE, shutdown.returnType)

        val setLocale = cls.getDeclaredMethod("nativeSetLocale", String::class.java)
        assertTrue(Modifier.isStatic(setLocale.modifiers))
        assertEquals(Void.TYPE, setLocale.returnType)

        val reportEvent = cls.getDeclaredMethod("nativeReportSystemEvent", Int::class.javaPrimitiveType)
        assertTrue(Modifier.isStatic(reportEvent.modifiers))
        assertEquals(Void.TYPE, reportEvent.returnType)

        val wakeNow = cls.getDeclaredMethod("nativeWakeNow")
        assertTrue(Modifier.isStatic(wakeNow.modifiers))
        assertEquals(Void.TYPE, wakeNow.returnType)

        val completeOp = cls.getDeclaredMethod(
            "nativeCompleteOp",
            Long::class.javaPrimitiveType,
            Int::class.javaPrimitiveType,
            ByteArray::class.java,
            String::class.java,
            Int::class.javaPrimitiveType,
        )
        assertTrue(Modifier.isStatic(completeOp.modifiers))
        assertEquals(Void.TYPE, completeOp.returnType)

        val dispatchOp = cls.getDeclaredMethod(
            "dispatchOp",
            Long::class.javaPrimitiveType,
            String::class.java,
            String::class.java,
            ByteArray::class.java,
        )
        assertFalse(Modifier.isStatic(dispatchOp.modifiers))
        assertEquals(Void.TYPE, dispatchOp.returnType)

        val dispatchImmediate = cls.getDeclaredMethod(
            "dispatchImmediate",
            String::class.java,
            String::class.java,
        )
        assertFalse(Modifier.isStatic(dispatchImmediate.modifiers))
        assertEquals(Void.TYPE, dispatchImmediate.returnType)
    }

    @Test
    fun statusAndEventCodeConstantsMatchAndroidPlatformJniRs() {
        assertEquals(0, AndroidPlatformHost.OP_OK)
        assertEquals(1, AndroidPlatformHost.OP_ERR_NOT_FOUND)
        assertEquals(2, AndroidPlatformHost.OP_ERR_PERMISSION_DENIED)
        assertEquals(3, AndroidPlatformHost.OP_ERR_ALREADY_EXISTS)
        assertEquals(4, AndroidPlatformHost.OP_ERR_TOO_LARGE)
        assertEquals(5, AndroidPlatformHost.OP_ERR_INVALID_REFERENCE)
        assertEquals(6, AndroidPlatformHost.OP_ERR_UNSUPPORTED)
        assertEquals(7, AndroidPlatformHost.OP_ERR_IO)
        assertEquals(8, AndroidPlatformHost.OP_ERR_OUTCOME_UNCERTAIN)
        assertEquals(10, AndroidPlatformHost.OP_ERR_CANCELLED)
        assertEquals(11, AndroidPlatformHost.OP_ERR_UNAVAILABLE)
        assertEquals(13, AndroidPlatformHost.OP_ERR_EMPTY)

        assertEquals(0, AndroidPlatformHost.eventCodeForName("screenLocked"))
        assertEquals(1, AndroidPlatformHost.eventCodeForName("willSleep"))
        assertEquals(2, AndroidPlatformHost.eventCodeForName("didWake"))
        assertEquals(3, AndroidPlatformHost.eventCodeForName("appActivated"))
        assertEquals(4, AndroidPlatformHost.eventCodeForName("appDeactivated"))
        assertNull(AndroidPlatformHost.eventCodeForName("unknown"))
    }

    @Test
    fun fileOpsEncodeSnakeCaseJsonAndReadFileBinaryFraming() {
        val harness = TestHarness()

        val support = harness.dispatch(1, "applicationSupportDirectory")
        assertEquals(AndroidPlatformHost.OP_OK, support.status)
        assertEquals("/data/user/0/tech.taicheng.keeva/no_backup", support.payload?.decodeToString())

        val open = harness.dispatch(2, "pickOpenFile", """{"extensions":["kdbx"]}""")
        assertEquals(AndroidPlatformHost.OP_OK, open.status)
        val openJson = JSONObject(open.payload!!.decodeToString())
        assertEquals("content://doc/1", openJson.getString("reference"))
        assertEquals("vault.kdbx", openJson.getString("display_name"))
        assertTrue(openJson.isNull("directory"))
        assertTrue(openJson.getBoolean("writable"))

        val save = harness.dispatch(3, "pickSaveFile", """{"suggestedName":"out.kdbx","extensions":["kdbx"]}""")
        assertEquals(AndroidPlatformHost.OP_OK, save.status)
        val saveJson = JSONObject(save.payload!!.decodeToString())
        assertEquals("grant-1", saveJson.getString("token"))
        assertEquals("out.kdbx", saveJson.getString("display_name"))
        val destId = saveJson.getJSONObject("destination_identity")
        assertEquals("auth", destId.getString("scope"))
        assertEquals("doc:1:2", destId.getString("value"))

        val read = harness.dispatch(4, "readFile", """{"reference":"content://doc/1","maxBytes":1024}""")
        assertEquals(AndroidPlatformHost.OP_OK, read.status)
        val framed = read.payload!!
        val metaLen = ByteBuffer.wrap(framed, 0, 4).order(ByteOrder.LITTLE_ENDIAN).int
        val metaJson = JSONObject(String(framed, 4, metaLen, Charsets.UTF_8))
        assertEquals("doc-id", metaJson.getJSONObject("identity").getString("value"))
        assertFalse(metaJson.getBoolean("writable"))
        assertArrayEquals(byteArrayOf(10, 20, 30, 40), framed.copyOfRange(4 + metaLen, framed.size))

        val replace = harness.dispatch(5, "atomicReplace", """{"reference":"content://doc/1"}""", byteArrayOf(1, 2, 3))
        assertEquals(AndroidPlatformHost.OP_OK, replace.status)
        val repId = JSONObject(replace.payload!!.decodeToString())
        assertEquals("auth", repId.getString("scope"))
        assertEquals("doc-new", repId.getString("value"))

        val created = harness.dispatch(6, "writeNewFile", """{"grant":"grant-1"}""", byteArrayOf(4, 5, 6))
        assertEquals(AndroidPlatformHost.OP_OK, created.status)
        val createdJson = JSONObject(created.payload!!.decodeToString())
        assertEquals("content://doc/2", createdJson.getString("reference"))
        assertEquals("created.kdbx", createdJson.getString("display_name"))
        assertEquals("created-id", createdJson.getJSONObject("identity").getString("value"))
    }

    @Test
    fun fileImmediateOpsPassRawStringNotJson() {
        val fakeFiles = FakeFilePort()
        val harness = TestHarness(filePort = fakeFiles)

        harness.host.dispatchImmediate("releaseReference", "content://doc/raw-ref")
        harness.host.dispatchImmediate("discardSaveGrant", "raw-grant-token")

        assertEquals(listOf("content://doc/raw-ref"), fakeFiles.released)
        assertEquals(listOf("raw-grant-token"), fakeFiles.discarded)
    }

    @Test
    fun fileAndKeychainAndImageErrorsForwardWhitelistedSystemErrors() {
        val errorFiles = object : FakeFilePort() {
            override fun readFile(
                reference: String,
                maxBytes: Long,
                callback: (Result<Map<String, Any?>>) -> Unit,
            ) = callback(
                Result.failure(
                    FileOpException("tooLarge", mapOf("domain" to "posix", "code" to 27)),
                ),
            )
        }
        val errorStore = object : FakeSecureStorePort() {
            override fun get(
                account: String,
                prompt: String,
                interactive: Boolean,
                callback: (Result<ByteArray>) -> Unit,
            ) = callback(
                Result.failure(
                    SecureStoreException("cancelled", mapOf("domain" to "android_biometric", "code" to 10)),
                ),
            )
        }
        val harness = TestHarness(filePort = errorFiles, storePort = errorStore)

        val fileErr = harness.dispatch(1, "readFile", """{"reference":"content://doc/1","maxBytes":10}""")
        assertEquals(AndroidPlatformHost.OP_ERR_TOO_LARGE, fileErr.status)
        assertEquals("posix", fileErr.sysDomain)
        assertEquals(27, fileErr.sysCode)

        val kcErr = harness.dispatch(2, "keychainGet", """{"account":"a","interactive":true,"prompt":"Unlock"}""")
        assertEquals(AndroidPlatformHost.OP_ERR_CANCELLED, kcErr.status)
        assertEquals("android_biometric", kcErr.sysDomain)
        assertEquals(10, kcErr.sysCode)

        val camErr = harness.dispatch(3, "captureCameraImage", """{"maxEdgePx":1024,"maxBytes":10000}""")
        assertEquals(AndroidPlatformHost.OP_ERR_PERMISSION_DENIED, camErr.status)

        val clipImgErr = harness.dispatch(4, "clipboardReadImage", """{"maxEdgePx":1024,"maxBytes":10000}""")
        assertEquals(AndroidPlatformHost.OP_ERR_EMPTY, clipImgErr.status)
    }

    @Test
    fun keychainClipboardUrlImageAndWebAuthDispatchProperly() {
        val fakeStore = FakeSecureStorePort()
        val fakeClip = FakeClipboardPort()
        val fakeUrl = FakeExternalUrlPort()
        val webAuth = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) = Unit
        })
        val harness = TestHarness(
            storePort = fakeStore,
            clipboardPort = fakeClip,
            urlPort = fakeUrl,
            webAuth = webAuth,
        )

        val putBytes = "synthetic-secret".encodeToByteArray()
        val put = harness.dispatch(
            1,
            "keychainPut",
            """{"account":"acct-1","policy":"biometryCurrentSet","prompt":"Enroll"}""",
            putBytes,
        )
        assertEquals(AndroidPlatformHost.OP_OK, put.status)
        assertTrue(putBytes.all { it == 0.toByte() })
        assertEquals(listOf(Triple("acct-1", "biometryCurrentSet", "Enroll")), fakeStore.puts)

        val get = harness.dispatch(2, "keychainGet", """{"account":"acct-1","interactive":false,"prompt":""}""")
        assertEquals(AndroidPlatformHost.OP_OK, get.status)
        assertEquals("secret-bytes", get.payload?.decodeToString())
        assertEquals(listOf(Triple("acct-1", "", false)), fakeStore.gets)

        val del = harness.dispatch(3, "keychainDelete", """{"account":"acct-1"}""")
        assertEquals(AndroidPlatformHost.OP_OK, del.status)
        assertEquals(listOf("acct-1"), fakeStore.deleted)

        val list = harness.dispatch(4, "keychainList")
        assertEquals(AndroidPlatformHost.OP_OK, list.status)
        val arr = JSONArray(list.payload!!.decodeToString())
        assertEquals("acct-1", arr.getString(0))
        assertEquals("acct-2", arr.getString(1))

        val bio = harness.dispatch(5, "biometricCapability")
        assertEquals(AndroidPlatformHost.OP_OK, bio.status)
        assertEquals("fingerprint", bio.payload?.decodeToString())

        val clipWrite = harness.dispatch(6, "clipboardWrite", """{"text":"abc","concealed":true}""")
        assertEquals(AndroidPlatformHost.OP_OK, clipWrite.status)
        assertEquals("tok-123", clipWrite.payload?.decodeToString())
        assertEquals("abc", fakeClip.lastText)
        assertEquals(true, fakeClip.lastConcealed)

        assertEquals("cleared", harness.dispatch(7, "clipboardClearIfToken", """{"token":"tok-123"}""").payload?.decodeToString())
        assertEquals("ownerChanged", harness.dispatch(8, "clipboardClearIfToken", """{"token":"stale"}""").payload?.decodeToString())
        assertEquals("failed", harness.dispatch(9, "clipboardClearIfToken", """{"token":"throw"}""").payload?.decodeToString())
        assertEquals("failed", harness.dispatch(10, "clipboardClearIfToken", """{"clipboardToken":"tok-123"}""").payload?.decodeToString())

        val urlOk = harness.dispatch(11, "openURL", "https://example.invalid/docs")
        assertEquals(AndroidPlatformHost.OP_OK, urlOk.status)
        assertArrayEquals(byteArrayOf(1), urlOk.payload)
        assertEquals("https://example.invalid/docs", fakeUrl.lastUrl)

        val urlBad = harness.dispatch(12, "openURL", "file:///etc/passwd")
        assertEquals(AndroidPlatformHost.OP_OK, urlBad.status)
        assertArrayEquals(byteArrayOf(0), urlBad.payload)

        val photo = harness.dispatch(13, "pickPhotoImage", """{"maxEdgePx":2048,"maxBytes":4096}""")
        assertEquals(AndroidPlatformHost.OP_OK, photo.status)
        assertArrayEquals(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47), photo.payload)

        harness.host.dispatchOp(
            14,
            "openWebAuth",
            """{"authUrl":"https://example.invalid/auth","callbackScheme":"keeva"}""",
            null,
        )
        assertEquals(13, harness.completions.size)
        webAuth.onNewIntent("keeva://cb?code=1")
        assertEquals(14, harness.completions.size)
        assertEquals(AndroidPlatformHost.OP_OK, harness.completions.last().status)
        assertEquals("keeva://cb?code=1", harness.completions.last().payload?.decodeToString())

        val unknown = harness.dispatch(15, "localIpcListen", "{}")
        assertEquals(AndroidPlatformHost.OP_ERR_UNSUPPORTED, unknown.status)
    }

    @Test
    fun interactiveOpsFailFastWithoutForegroundActivityWhileHeadlessOpsSucceed() {
        val harness = TestHarness(activeActivity = false, mediaActivity = false, webAuth = null)

        assertEquals(AndroidPlatformHost.OP_ERR_UNAVAILABLE, harness.dispatch(1, "pickOpenFile", "{}").status)
        assertEquals(AndroidPlatformHost.OP_ERR_UNAVAILABLE, harness.dispatch(2, "pickSaveFile", "{}").status)
        assertEquals(AndroidPlatformHost.OP_ERR_UNAVAILABLE, harness.dispatch(3, "pickPhotoImage", """{"maxEdgePx":100,"maxBytes":100}""").status)
        assertEquals(AndroidPlatformHost.OP_ERR_UNAVAILABLE, harness.dispatch(4, "captureCameraImage", """{"maxEdgePx":100,"maxBytes":100}""").status)
        assertEquals(AndroidPlatformHost.OP_ERR_UNAVAILABLE, harness.dispatch(5, "openWebAuth", """{"authUrl":"https://example.invalid","callbackScheme":"keeva"}""").status)

        val bioPutBytes = "secret".encodeToByteArray()
        assertEquals(
            AndroidPlatformHost.OP_ERR_UNAVAILABLE,
            harness.dispatch(
                6,
                "keychainPut",
                """{"account":"a","policy":"biometryCurrentSet","prompt":"Enroll"}""",
                bioPutBytes,
            ).status,
        )
        assertTrue(bioPutBytes.all { it == 0.toByte() })

        // Headless ops continue to succeed with no Activity attached.
        assertEquals(AndroidPlatformHost.OP_OK, harness.dispatch(7, "applicationSupportDirectory").status)
        assertEquals(AndroidPlatformHost.OP_OK, harness.dispatch(8, "keychainList").status)
        assertEquals(AndroidPlatformHost.OP_OK, harness.dispatch(9, "clipboardWrite", """{"text":"x","concealed":true}""").status)
        assertEquals(AndroidPlatformHost.OP_OK, harness.dispatch(10, "readFile", """{"reference":"content://doc/1","maxBytes":100}""").status)
        assertEquals(AndroidPlatformHost.OP_OK, harness.dispatch(11, "openURL", "https://example.invalid").status)
        assertEquals(AndroidPlatformHost.OP_OK, harness.dispatch(12, "biometricCapability").status)
    }

    @Test
    fun systemEventMonitorReportsCodesAndWakesOnResume() {
        var registeredReceiver: BroadcastReceiver? = null
        var unregistered = false
        val registrar = object : BroadcastRegistrar {
            override fun register(receiver: BroadcastReceiver, filter: IntentFilter) {
                registeredReceiver = receiver
            }

            override fun unregister(receiver: BroadcastReceiver) {
                unregistered = true
            }
        }
        val harness = TestHarness()
        val monitor = SystemEventMonitor(registrar) { name -> harness.host.handleSystemEvent(name) }
        harness.host.systemEventMonitor = monitor
        assertNotNull(registeredReceiver)

        monitor.handleBroadcastAction(Intent.ACTION_SCREEN_OFF)
        monitor.handleBroadcastAction(Intent.ACTION_SCREEN_ON)
        harness.host.onMainActivityResumed(isDeviceLocked = false)
        harness.host.onMainActivityStopped()
        harness.host.onMainActivityResumed(isDeviceLocked = true)

        assertEquals(
            listOf(
                AndroidPlatformHost.EVENT_SCREEN_LOCKED,
                AndroidPlatformHost.EVENT_DID_WAKE,
                AndroidPlatformHost.EVENT_APP_ACTIVATED,
                AndroidPlatformHost.EVENT_APP_DEACTIVATED,
                AndroidPlatformHost.EVENT_SCREEN_LOCKED,
                AndroidPlatformHost.EVENT_APP_ACTIVATED,
            ),
            harness.events,
        )
        assertEquals(2, harness.wakeCount)
        assertFalse(unregistered)

        harness.host.close()
        assertTrue(unregistered)
    }

    @Test
    fun windowSecurityEnablesSecureFlagOnlyForNonDebuggableBuilds() {
        assertFalse(WindowSecurity.shouldApplySecureFlag(applicationFlags = ApplicationInfo.FLAG_DEBUGGABLE))
        assertTrue(WindowSecurity.shouldApplySecureFlag(applicationFlags = 0))
    }

    @Test
    fun channelBindingRegistryProtectsNewerHostChannelsWhenOldHostDetaches() {
        val registry = ChannelOwnerRegistry()
        val messengerKey = Any()
        val host1 = Any()
        val host2 = Any()

        registry.claim(messengerKey, host1)
        assertTrue(registry.isOwner(messengerKey, host1))
        assertFalse(registry.isOwner(messengerKey, host2))

        registry.claim(messengerKey, host2)
        assertFalse(registry.releaseIfOwner(messengerKey, host1))
        assertTrue(registry.isOwner(messengerKey, host2))

        assertTrue(registry.releaseIfOwner(messengerKey, host2))
        assertFalse(registry.isOwner(messengerKey, host2))
    }

    @Test
    fun systemFillNotifierAcceptsOnlyExplicitTrueSuccessAndFailsOnDetachOrNullOrError() {
        val pendingReplies = ArrayDeque<BinaryMessenger.BinaryReply?>()
        val messenger = object : BinaryMessenger {
            override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)
            override fun send(
                channel: String,
                message: ByteBuffer?,
                callback: BinaryMessenger.BinaryReply?,
            ) {
                pendingReplies.addLast(callback)
            }

            override fun setMessageHandler(
                channel: String,
                handler: BinaryMessenger.BinaryMessageHandler?,
            ) = Unit
        }
        val codec = StandardMethodCodec.INSTANCE
        val fillChannel = MethodChannel(messenger, SystemFillBridgeHandler.CHANNEL)
        val notifier = SystemFillNotifier()

        val detachedAcks = mutableListOf<Boolean>()
        notifier.notifyPendingFillRequestChanged { detachedAcks += it }
        assertEquals(listOf(false), detachedAcks)

        notifier.attach(fillChannel)

        fun runCase(replyPayload: ByteBuffer?): List<Boolean> {
            val acks = mutableListOf<Boolean>()
            notifier.notifyPendingFillRequestChanged { acks += it }
            val reply = pendingReplies.removeFirst()
            requireNotNull(reply).reply(replyPayload?.duplicate()?.apply { flip() })
            return acks
        }

        assertEquals(listOf(true), runCase(codec.encodeSuccessEnvelope(true)))
        assertEquals(listOf(false), runCase(codec.encodeSuccessEnvelope(null)))
        assertEquals(listOf(false), runCase(codec.encodeSuccessEnvelope(false)))
        assertEquals(listOf(false), runCase(codec.encodeSuccessEnvelope("true")))
        assertEquals(listOf(false), runCase(codec.encodeErrorEnvelope("failed", null, null)))
        assertEquals(listOf(false), runCase(null))

        val inflightAcks = mutableListOf<Boolean>()
        notifier.notifyPendingFillRequestChanged { inflightAcks += it }
        val lateReply = pendingReplies.removeFirst()
        notifier.detach()
        assertEquals(listOf(false), inflightAcks)
        requireNotNull(lateReply).reply(codec.encodeSuccessEnvelope(true).apply { flip() })
        assertEquals(listOf(false), inflightAcks)
    }

    @Test
    fun systemFillChannelSendsPendingFillRequestChangedWithNullArgsAndDetachesSafely() {
        val sentMessages = mutableListOf<Pair<String, MethodCall>>()
        val activeHandlers = mutableMapOf<String, BinaryMessenger.BinaryMessageHandler?>()
        val messenger = object : BinaryMessenger {
            override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)
            override fun send(
                channel: String,
                message: ByteBuffer?,
                callback: BinaryMessenger.BinaryReply?,
            ) {
                val buf = requireNotNull(message).duplicate().apply { rewind() }
                sentMessages += channel to StandardMethodCodec.INSTANCE.decodeMethodCall(buf)
            }

            override fun setMessageHandler(
                channel: String,
                handler: BinaryMessenger.BinaryMessageHandler?,
            ) {
                activeHandlers[channel] = handler
            }
        }
        val registry = ChannelOwnerRegistry()
        val host1 = Any()
        val host2 = Any()
        val fillChannel = MethodChannel(messenger, SystemFillBridgeHandler.CHANNEL)
        registry.claim(messenger, host1)
        fillChannel.setMethodCallHandler(
            SystemFillBridgeHandler(settingsPort = object : SystemFillSettingsPort {
                override fun status() = SystemFillStatusSnapshot(true)
                override fun openSystemSettings() = true
            }),
        )
        assertNotNull(activeHandlers[SystemFillBridgeHandler.CHANNEL])
        registry.claim(messenger, host2)
        fillChannel.invokeMethod(SystemFillBridgeHandler.METHOD_PENDING_FILL_REQUEST_CHANGED, null)
        assertEquals(1, sentMessages.size)
        assertEquals(SystemFillBridgeHandler.CHANNEL, sentMessages[0].first)
        assertEquals("pendingFillRequestChanged", sentMessages[0].second.method)
        assertNull(sentMessages[0].second.arguments)

        if (registry.releaseIfOwner(messenger, host1)) {
            fillChannel.setMethodCallHandler(null)
        }
        assertNotNull(activeHandlers[SystemFillBridgeHandler.CHANNEL])
        if (registry.releaseIfOwner(messenger, host2)) {
            fillChannel.setMethodCallHandler(null)
        }
        assertNull(activeHandlers[SystemFillBridgeHandler.CHANNEL])
    }
}
