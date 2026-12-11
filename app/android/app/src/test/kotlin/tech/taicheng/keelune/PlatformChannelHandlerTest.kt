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
        val recordedPuts = mutableListOf<Triple<String, String, String>>()
        val fakeStore = object : SecureStorePort {
            override fun put(
                account: String,
                bytes: ByteArray,
                policy: String,
                prompt: String,
                callback: (Result<Unit>) -> Unit,
            ) {
                recordedPuts += Triple(account, policy, prompt)
                bytes.fill(0)
                callback(Result.success(Unit))
            }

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
            override fun clearIfToken(token: String): ClipboardClearResult = when (token) {
                "clip-1" -> ClipboardClearResult.CLEARED
                "bg-fail" -> ClipboardClearResult.FAILED
                "throw-fail" -> throw SecurityException("background")
                else -> ClipboardClearResult.OWNER_CHANGED
            }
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
        val bioPutBytes = "bio-put-secret".encodeToByteArray()
        assertEquals(
            DispatchResult.Success(null),
            dispatchSync(
                handler,
                "keychainPut",
                mapOf(
                    "account" to "acct-1",
                    "bytes" to bioPutBytes,
                    "policy" to "biometryCurrentSet",
                    "prompt" to "Verify Enrollment",
                ),
            ),
        )
        assertTrue(bioPutBytes.all { it == 0.toByte() })

        val devPutBytes = "dev-put-secret".encodeToByteArray()
        assertEquals(
            DispatchResult.Success(null),
            dispatchSync(
                handler,
                "keychainPut",
                mapOf(
                    "account" to "acct-2",
                    "bytes" to devPutBytes,
                    "policy" to "whenUnlockedThisDeviceOnly",
                    "prompt" to "",
                ),
            ),
        )
        assertTrue(devPutBytes.all { it == 0.toByte() })

        val missingPromptBytes = "missing-prompt-secret".encodeToByteArray()
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync(
                handler,
                "keychainPut",
                mapOf(
                    "account" to "acct-3",
                    "bytes" to missingPromptBytes,
                    "policy" to "biometryCurrentSet",
                ),
            ),
        )
        assertTrue(missingPromptBytes.all { it == 0.toByte() })

        val invalidPromptTypeBytes = "invalid-prompt-secret".encodeToByteArray()
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync(
                handler,
                "keychainPut",
                mapOf(
                    "account" to "acct-4",
                    "bytes" to invalidPromptTypeBytes,
                    "policy" to "biometryCurrentSet",
                    "prompt" to 123,
                ),
            ),
        )
        assertTrue(invalidPromptTypeBytes.all { it == 0.toByte() })
        assertEquals(
            listOf(
                Triple("acct-1", "biometryCurrentSet", "Verify Enrollment"),
                Triple("acct-2", "whenUnlockedThisDeviceOnly", ""),
            ),
            recordedPuts,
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
            DispatchResult.Success("cleared"),
            dispatchSync(handler, "clipboardClearIfToken", mapOf("clipboardToken" to "clip-1")),
        )
        assertEquals(
            DispatchResult.Success("ownerChanged"),
            dispatchSync(handler, "clipboardClearIfToken", mapOf("clipboardToken" to "stale")),
        )
        assertEquals(
            DispatchResult.Success("failed"),
            dispatchSync(handler, "clipboardClearIfToken", mapOf("clipboardToken" to "bg-fail")),
        )
        assertEquals(
            DispatchResult.Success("failed"),
            dispatchSync(handler, "clipboardClearIfToken", mapOf("clipboardToken" to "throw-fail")),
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
    fun clipboardDispatchRejectsMissingOrInvalidConcealedAndReturnsFailedForEmptyOrMissingToken() {
        val fakeClipboard = object : ClipboardPort {
            override fun write(text: String, concealed: Boolean): String = "clip-1"
            override fun clearIfToken(token: String): ClipboardClearResult =
                if (token.isEmpty()) ClipboardClearResult.FAILED else ClipboardClearResult.OWNER_CHANGED
        }
        val handler = PlatformChannelHandler(
            supportDirectoryProvider = { "/synthetic" },
            clipboardPort = fakeClipboard,
        )

        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync(handler, "clipboardWrite", mapOf("text" to "abc")),
        )
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync(handler, "clipboardWrite", mapOf("text" to "abc", "concealed" to "true")),
        )
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync(handler, "clipboardWrite", mapOf("concealed" to true)),
        )
        assertEquals(
            DispatchResult.Success("failed"),
            dispatchSync(handler, "clipboardClearIfToken", emptyMap<String, Any?>()),
        )
        assertEquals(
            DispatchResult.Success("failed"),
            dispatchSync(handler, "clipboardClearIfToken", mapOf("clipboardToken" to "")),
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
        assertEquals(
            DispatchResult.NotImplemented,
            dispatchSync(handler, "setMenuItems"),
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

    private class RecordingSink : EventChannel.EventSink {
        val received = mutableListOf<Any?>()
        override fun success(event: Any?) {
            received.add(event)
        }

        override fun error(errorCode: String?, errorMessage: String?, errorDetails: Any?) {}

        override fun endOfStream() {}
    }

    @Test
    fun stateChangedReachesEveryOtherRegisteredEngineButNotTheSender() {
        val notifier = StateChangeNotifier()
        val main = PlatformChannelHandler(
            supportDirectoryProvider = { "/synthetic" },
            stateNotifier = notifier,
        )
        val autofill = PlatformChannelHandler(
            supportDirectoryProvider = { "/synthetic" },
            stateNotifier = notifier,
        )
        val mainSink = RecordingSink()
        val autofillSink = RecordingSink()
        main.onListen(null, mainSink)
        autofill.onListen(null, autofillSink)
        notifier.register(main)
        notifier.register(autofill)

        assertEquals(DispatchResult.Success(null), dispatchSync(autofill, "stateChanged"))
        assertEquals(listOf<Any?>(mapOf("event" to "stateChanged")), mainSink.received)
        assertTrue(autofillSink.received.isEmpty())

        notifier.unregister(main)
        dispatchSync(autofill, "stateChanged")
        assertEquals(1, mainSink.received.size)
    }

    @Test
    fun stateChangedWithoutNotifierSucceedsAsNoOp() {
        val handler = PlatformChannelHandler(supportDirectoryProvider = { "/synthetic" })
        assertEquals(DispatchResult.Success(null), dispatchSync(handler, "stateChanged"))
    }

    @Test
    fun windowSecurityEnablesSecureFlagOnlyForNonDebuggableBuilds() {
        assertFalse(WindowSecurity.shouldApplySecureFlag(applicationFlags = android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE))
        assertTrue(WindowSecurity.shouldApplySecureFlag(applicationFlags = 0))
    }

    @Test
    fun domainDispatchersHandleTheirOwnMethodsAndReturnFalseForOthers() {
        val fileDispatch = FileChannelDispatch(filePort = null)
        val secureDispatch = SecureStoreChannelDispatch(secureStorePort = null)
        val clipboardDispatch = ClipboardChannelDispatch(clipboardPort = null)
        val imageDispatch = ImageCaptureChannelDispatch(imageCapturePort = null)
        val navDispatch = ExternalNavigationChannelDispatch(externalUrlPort = null, webAuthPort = null)

        var seen: DispatchResult? = null
        assertTrue(fileDispatch.dispatch("readFile", null) { seen = it })
        assertEquals(DispatchResult.Error("unsupported"), seen)
        assertFalse(fileDispatch.dispatch("keychainGet", null) { })

        seen = null
        assertTrue(secureDispatch.dispatch("keychainList", null) { seen = it })
        assertEquals(DispatchResult.Error("unsupported"), seen)
        assertFalse(secureDispatch.dispatch("readFile", null) { })

        seen = null
        assertTrue(clipboardDispatch.dispatch("clipboardWrite", null) { seen = it })
        assertEquals(DispatchResult.Error("unsupported"), seen)
        assertFalse(clipboardDispatch.dispatch("pickPhotoImage", null) { })

        seen = null
        assertTrue(imageDispatch.dispatch("captureCameraImage", null) { seen = it })
        assertEquals(DispatchResult.Error("unsupported"), seen)
        assertFalse(imageDispatch.dispatch("openURL", null) { })

        seen = null
        assertTrue(navDispatch.dispatch("openWebAuth", null) { seen = it })
        assertEquals(DispatchResult.Error("unsupported"), seen)
        assertFalse(navDispatch.dispatch("clipboardWrite", null) { })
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

        // Host 2 binds the same messenger before Host 1 detaches.
        registry.claim(messengerKey, host2)
        assertFalse(registry.releaseIfOwner(messengerKey, host1))
        assertTrue(registry.isOwner(messengerKey, host2))

        // Host 2 detaching clears the messenger binding cleanly.
        assertTrue(registry.releaseIfOwner(messengerKey, host2))
        assertFalse(registry.isOwner(messengerKey, host2))
    }

    @Test
    fun eventChannelReattachFromOldCancelThenNewListenPreservesNewEventSink() {
        val handler = PlatformChannelHandler(supportDirectoryProvider = { "/synthetic" })
        val firstSink = RecordingSink()
        val secondSink = RecordingSink()

        handler.onListen(null, firstSink)
        handler.onCancel(null)
        handler.onListen(null, secondSink)

        assertTrue(handler.emitSystemEvent("appActivated"))
        assertTrue(firstSink.received.isEmpty())
        assertEquals(listOf<Any?>("appActivated"), secondSink.received)
    }

    @Test
    fun systemFillChannelSendsPendingFillRequestChangedWithNullArgsAndDetachesSafely() {
        val sentMessages = mutableListOf<Pair<String, io.flutter.plugin.common.MethodCall>>()
        val activeHandlers = mutableMapOf<String, io.flutter.plugin.common.BinaryMessenger.BinaryMessageHandler?>()
        val messenger = object : io.flutter.plugin.common.BinaryMessenger {
            override fun send(channel: String, message: java.nio.ByteBuffer?) {
                send(channel, message, null)
            }

            override fun send(
                channel: String,
                message: java.nio.ByteBuffer?,
                callback: io.flutter.plugin.common.BinaryMessenger.BinaryReply?,
            ) {
                val buf = requireNotNull(message).duplicate().apply { rewind() }
                val decoded = io.flutter.plugin.common.StandardMethodCodec.INSTANCE.decodeMethodCall(buf)
                sentMessages += channel to decoded
            }

            override fun setMessageHandler(
                channel: String,
                handler: io.flutter.plugin.common.BinaryMessenger.BinaryMessageHandler?,
            ) {
                activeHandlers[channel] = handler
            }
        }

        val registry = ChannelOwnerRegistry()
        val host1 = Any()
        val host2 = Any()
        val fillChannel = io.flutter.plugin.common.MethodChannel(messenger, SystemFillBridgeHandler.CHANNEL)
        val eventChannel = io.flutter.plugin.common.EventChannel(messenger, AndroidHostWiring.EVENT_CHANNEL)

        registry.claim(messenger, host1)
        val handler1 = PlatformChannelHandler(supportDirectoryProvider = { "/synthetic" })
        fillChannel.setMethodCallHandler(
            SystemFillBridgeHandler(settingsPort = object : SystemFillSettingsPort {
                override fun status() = SystemFillStatusSnapshot(true)
                override fun openSystemSettings() = true
            }),
        )
        eventChannel.setStreamHandler(handler1)
        assertTrue(activeHandlers[SystemFillBridgeHandler.CHANNEL] != null)
        assertTrue(activeHandlers[AndroidHostWiring.EVENT_CHANNEL] != null)

        // Host 2 claims the same messenger and sends one-way refresh signal.
        registry.claim(messenger, host2)
        val handler2 = PlatformChannelHandler(supportDirectoryProvider = { "/synthetic" })
        fillChannel.setMethodCallHandler(
            SystemFillBridgeHandler(settingsPort = object : SystemFillSettingsPort {
                override fun status() = SystemFillStatusSnapshot(true)
                override fun openSystemSettings() = true
            }),
        )
        eventChannel.setStreamHandler(handler2)
        fillChannel.invokeMethod(SystemFillBridgeHandler.METHOD_PENDING_FILL_REQUEST_CHANGED, null)

        assertEquals(1, sentMessages.size)
        assertEquals(SystemFillBridgeHandler.CHANNEL, sentMessages[0].first)
        assertEquals("pendingFillRequestChanged", sentMessages[0].second.method)
        assertEquals(null, sentMessages[0].second.arguments)

        // Late detach of host 1 must NOT wipe host 2's active handlers.
        if (registry.releaseIfOwner(messenger, host1)) {
            fillChannel.setMethodCallHandler(null)
            eventChannel.setStreamHandler(null)
        }
        assertTrue(activeHandlers[SystemFillBridgeHandler.CHANNEL] != null)
        assertTrue(activeHandlers[AndroidHostWiring.EVENT_CHANNEL] != null)

        // Detach of active owner host 2 clears handlers cleanly.
        if (registry.releaseIfOwner(messenger, host2)) {
            fillChannel.setMethodCallHandler(null)
            eventChannel.setStreamHandler(null)
        }
        assertEquals(null, activeHandlers[SystemFillBridgeHandler.CHANNEL])
        assertEquals(null, activeHandlers[AndroidHostWiring.EVENT_CHANNEL])
    }

    @Test
    fun systemFillNotifierAcceptsOnlyExplicitTrueSuccessAndFailsOnDetachOrNullOrError() {
        val pendingReplies = ArrayDeque<io.flutter.plugin.common.BinaryMessenger.BinaryReply?>()
        val messenger = object : io.flutter.plugin.common.BinaryMessenger {
            override fun send(channel: String, message: java.nio.ByteBuffer?) = send(channel, message, null)
            override fun send(
                channel: String,
                message: java.nio.ByteBuffer?,
                callback: io.flutter.plugin.common.BinaryMessenger.BinaryReply?,
            ) {
                pendingReplies.addLast(callback)
            }

            override fun setMessageHandler(
                channel: String,
                handler: io.flutter.plugin.common.BinaryMessenger.BinaryMessageHandler?,
            ) = Unit
        }
        val codec = io.flutter.plugin.common.StandardMethodCodec.INSTANCE
        val fillChannel = io.flutter.plugin.common.MethodChannel(messenger, SystemFillBridgeHandler.CHANNEL)
        val notifier = SystemFillNotifier()

        // Detached notifier reports false immediately.
        val detachedAcks = mutableListOf<Boolean>()
        notifier.notifyPendingFillRequestChanged { detachedAcks += it }
        assertEquals(listOf(false), detachedAcks)

        notifier.attach(fillChannel)

        fun runCase(replyPayload: java.nio.ByteBuffer?): List<Boolean> {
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
        // Empty byte buffer triggers MethodChannel.Result.notImplemented().
        assertEquals(listOf(false), runCase(null))

        // Detaching while reply is in flight settles false once and ignores late success(true).
        val inflightAcks = mutableListOf<Boolean>()
        notifier.notifyPendingFillRequestChanged { inflightAcks += it }
        val lateReply = pendingReplies.removeFirst()
        notifier.detach()
        assertEquals(listOf(false), inflightAcks)
        requireNotNull(lateReply).reply(codec.encodeSuccessEnvelope(true).apply { flip() })
        assertEquals(listOf(false), inflightAcks)
    }
}
