package tech.taicheng.keelune

import io.flutter.plugin.common.EventChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PlatformChannelHandlerTest {
    private fun dispatchSync(
        handler: PlatformChannelHandler,
        method: String,
        arguments: Any? = null,
    ): DispatchResult {
        var captured: DispatchResult? = null
        handler.dispatchAsync(method, arguments) { result ->
            captured = result
        }
        return requireNotNull(captured)
    }

    @Test
    fun applicationSupportDirectoryReturnsProvidedPath() {
        val handler = PlatformChannelHandler(
            supportDirectoryProvider = { "/data/user/0/tech.taicheng.keelune/no_backup" },
        )
        val response = dispatchSync(handler, "applicationSupportDirectory")
        assertEquals(
            DispatchResult.Success("/data/user/0/tech.taicheng.keelune/no_backup"),
            response,
        )
    }

    @Test
    fun desktopAndUnwiredCapabilitiesReturnUnsupported() {
        val handler = PlatformChannelHandler(supportDirectoryProvider = { "/synthetic" })
        val expectedUnsupported = listOf(
            "pickOpenFile",
            "pickSaveFile",
            "localIpcListen",
            "localIpcStop",
            "localIpcSend",
            "localIpcClose",
            "createReference",
            "releaseReference",
            "discardHandle",
            "readFile",
            "atomicReplace",
            "writeNewFile",
            "discardSaveGrant",
            "keychainPut",
            "keychainGet",
            "keychainDelete",
            "keychainList",
            "biometricCapability",
            "clipboardWrite",
            "clipboardClearIfToken",
            "clipboardReadImage",
            "pickPhotoImage",
            "captureCameraImage",
            "captureScreenImage",
            "setMenuItems",
            "setStatusItem",
            "activateWindow",
            "hideWindow",
            "requestApplicationTermination",
            "openURL",
            "openWebAuth",
            "revealInFileManager",
        )
        for (method in expectedUnsupported) {
            assertEquals(
                "Expected $method to return unsupported",
                DispatchResult.Error("unsupported"),
                dispatchSync(handler, method),
            )
        }
    }

    @Test
    fun wiredPortsDispatchArgumentsAndForwardErrors() {
        val fakeFiles = object : FilePort {
            override fun pickOpenFile(
                extensions: List<String>,
                callback: (Result<Map<String, Any?>?>) -> Unit,
            ) = callback(Result.success(mapOf("reference" to "content://doc/1", "displayName" to "a.kdbx")))

            override fun pickSaveFile(
                suggestedName: String,
                extensions: List<String>,
                callback: (Result<Map<String, Any?>?>) -> Unit,
            ) = callback(Result.success(mapOf("token" to "g1", "displayName" to suggestedName)))

            override fun releaseReference(reference: String, callback: (Result<Unit>) -> Unit) =
                callback(Result.success(Unit))

            override fun readFile(
                reference: String,
                maxBytes: Long,
                callback: (Result<Map<String, Any?>>) -> Unit,
            ) = callback(
                Result.failure(
                    FileOpException("tooLarge", mapOf("domain" to "posix", "code" to 27)),
                ),
            )

            override fun atomicReplace(
                reference: String,
                bytes: ByteArray,
                callback: (Result<Map<String, Any>?>) -> Unit,
            ) = callback(Result.success(mapOf("scope" to "auth", "value" to "doc")))

            override fun writeNewFile(
                grant: String,
                bytes: ByteArray,
                callback: (Result<Map<String, Any?>>) -> Unit,
            ) = callback(Result.success(mapOf("reference" to "content://doc/2", "displayName" to "n.kdbx")))

            override fun discardSaveGrant(grant: String, callback: (Result<Unit>) -> Unit) =
                callback(Result.success(Unit))
        }
        val fakeStore = object : SecureStorePort {
            override fun put(
                account: String,
                bytes: ByteArray,
                policy: String,
                callback: (Result<Unit>) -> Unit,
            ) = callback(Result.success(Unit))

            override fun get(
                account: String,
                prompt: String,
                callback: (Result<ByteArray>) -> Unit,
            ) = callback(Result.failure(SecureStoreException("notFound")))

            override fun delete(account: String, callback: (Result<Unit>) -> Unit) =
                callback(Result.success(Unit))

            override fun list(callback: (Result<List<String>>) -> Unit) =
                callback(Result.success(listOf("acct-1")))

            override fun biometricCapability(callback: (Result<String>) -> Unit) =
                callback(Result.success("fingerprint"))
        }
        val fakeClipboard = object : ClipboardPort {
            override fun write(text: String, concealed: Boolean): String = "clip-1"
            override fun clearIfToken(token: String): Boolean = token == "clip-1"
        }
        val fakeUrl = object : ExternalUrlPort {
            override fun open(url: String): Boolean = url.startsWith("https://")
        }
        val fakeImages = object : ImageCapturePort {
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

        val handler = PlatformChannelHandler(
            supportDirectoryProvider = { "/synthetic" },
            filePort = fakeFiles,
            secureStorePort = fakeStore,
            clipboardPort = fakeClipboard,
            externalUrlPort = fakeUrl,
            imageCapturePort = fakeImages,
        )

        assertEquals(
            DispatchResult.Error("tooLarge", details = mapOf("domain" to "posix", "code" to 27)),
            dispatchSync(handler, "readFile", mapOf("reference" to "content://doc/1", "maxBytes" to 10)),
        )
        assertEquals(
            DispatchResult.Error("notFound"),
            dispatchSync(handler, "keychainGet", mapOf("account" to "acct-1", "prompt" to "Auth")),
        )
        assertEquals(
            DispatchResult.Success(listOf("acct-1")),
            dispatchSync(handler, "keychainList"),
        )
        assertEquals(
            DispatchResult.Success("fingerprint"),
            dispatchSync(handler, "biometricCapability"),
        )
        assertEquals(
            DispatchResult.Success("clip-1"),
            dispatchSync(handler, "clipboardWrite", mapOf("text" to "abc", "concealed" to true)),
        )
        assertEquals(
            DispatchResult.Success(true),
            dispatchSync(handler, "clipboardClearIfToken", mapOf("clipboardToken" to "clip-1")),
        )
        assertEquals(
            DispatchResult.Success(true),
            dispatchSync(handler, "openURL", mapOf("url" to "https://example.org")),
        )
        assertEquals(
            DispatchResult.Success(false),
            dispatchSync(handler, "openURL", mapOf("url" to "file:///etc/passwd")),
        )
        val pickedPhoto = dispatchSync(
            handler,
            "pickPhotoImage",
            mapOf("maxEdgePx" to 2560, "maxBytes" to 1024),
        ) as DispatchResult.Success
        assertTrue((pickedPhoto.value as ByteArray).contentEquals(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47)))
        assertEquals(
            DispatchResult.Error("permissionDenied"),
            dispatchSync(handler, "captureCameraImage", mapOf("maxEdgePx" to 2560, "maxBytes" to 1024)),
        )
        assertEquals(
            DispatchResult.Error("empty"),
            dispatchSync(handler, "clipboardReadImage", mapOf("maxEdgePx" to 4096, "maxBytes" to 1024)),
        )
        assertEquals(
            DispatchResult.Error("failed"),
            dispatchSync(handler, "pickPhotoImage", mapOf("maxEdgePx" to 0, "maxBytes" to 1024)),
        )
    }

    @Test
    fun webAuthChannelWaitsAndReturnsTheRawCallbackFromTheFormalAdapter() {
        val launched = mutableListOf<String>()
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) {
                launched.add(authUrl)
            }
        })
        val handler = PlatformChannelHandler(
            supportDirectoryProvider = { "/synthetic" },
            webAuthPort = adapter,
        )
        val responses = mutableListOf<DispatchResult>()
        val authUrl = "https://example.invalid/authorize?state=synthetic"
        val callbackUri = "keelune://auth/dropbox?code=synthetic%2Bvalue&state=unverified"
        handler.dispatchAsync(
            "openWebAuth",
            mapOf("authUrl" to authUrl, "callbackScheme" to "keelune"),
            responses::add,
        )
        assertEquals(listOf(authUrl), launched)
        assertTrue("The channel must await the system callback", responses.isEmpty())
        adapter.onNewIntent(callbackUri)
        adapter.onNewIntent(callbackUri)
        adapter.close()
        assertEquals(listOf(DispatchResult.Success(callbackUri)), responses)
    }

    @Test
    fun webAuthChannelForwardsCancellationAndClassifiedLaunchFailures() {
        for (code in listOf("unsupported", "failed")) {
            val adapter = AndroidWebAuth(object : CustomTabsBackend {
                override fun launch(authUrl: String) {
                    throw WebAuthException(code)
                }
            })
            val handler = PlatformChannelHandler(
                supportDirectoryProvider = { "/synthetic" },
                webAuthPort = adapter,
            )
            assertEquals(
                DispatchResult.Error(code),
                dispatchSync(handler, "openWebAuth", mapOf(
                    "authUrl" to "https://example.invalid/authorize",
                    "callbackScheme" to "keelune",
                )),
            )
        }
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) = Unit
        })
        val handler = PlatformChannelHandler(
            supportDirectoryProvider = { "/synthetic" },
            webAuthPort = adapter,
        )
        val responses = mutableListOf<DispatchResult>()
        handler.dispatchAsync(
            "openWebAuth",
            mapOf("authUrl" to "https://example.invalid/authorize", "callbackScheme" to "keelune"),
            responses::add,
        )
        adapter.onPause()
        adapter.onResume()
        assertEquals(listOf(DispatchResult.Error("cancelled")), responses)
        assertEquals(DispatchResult.Error("failed"), dispatchSync(handler, "openWebAuth"))
    }

    @Test
    fun unknownMethodReturnsNotImplemented() {
        val handler = PlatformChannelHandler(supportDirectoryProvider = { "/synthetic" })
        assertEquals(
            DispatchResult.NotImplemented,
            dispatchSync(handler, "unknownCapability"),
        )
    }

    @Test
    fun emitSystemEventForwardsDeclaredEventsAndIgnoresUnknownOrDetached() {
        val handler = PlatformChannelHandler(supportDirectoryProvider = { "/synthetic" })
        assertFalse(handler.emitSystemEvent("screenLocked"))

        val received = mutableListOf<Any?>()
        val sink = object : EventChannel.EventSink {
            override fun success(event: Any?) {
                received.add(event)
            }

            override fun error(errorCode: String?, errorMessage: String?, errorDetails: Any?) {}

            override fun endOfStream() {}
        }

        handler.onListen(null, sink)
        for (event in PlatformChannelHandler.SYSTEM_EVENTS) {
            assertTrue(handler.emitSystemEvent(event))
        }
        assertFalse(handler.emitSystemEvent("unexpectedEvent"))
        assertEquals(PlatformChannelHandler.SYSTEM_EVENTS, received)

        handler.onCancel(null)
        assertFalse(handler.emitSystemEvent("appActivated"))
    }
}
