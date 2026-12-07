package tech.taicheng.keelune

import io.flutter.plugin.common.EventChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PlatformChannelHandlerTest {
    @Test
    fun applicationSupportDirectoryReturnsProvidedPath() {
        val handler = PlatformChannelHandler { "/data/user/0/tech.taicheng.keelune/no_backup" }
        val response = handler.dispatch("applicationSupportDirectory", null)
        assertEquals(
            DispatchResult.Success("/data/user/0/tech.taicheng.keelune/no_backup"),
            response,
        )
    }

    @Test
    fun unimplementedAndDesktopCapabilitiesReturnUnsupported() {
        val handler = PlatformChannelHandler { "/synthetic" }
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
            "captureScreenImage",
            "setMenuItems",
            "setStatusItem",
            "activateWindow",
            "hideWindow",
            "requestApplicationTermination",
            "openURL",
            "revealInFileManager",
        )
        for (method in expectedUnsupported) {
            assertEquals(
                "Expected $method to return unsupported",
                DispatchResult.Error("unsupported"),
                handler.dispatch(method, null),
            )
        }
    }

    @Test
    fun unknownMethodReturnsNotImplemented() {
        val handler = PlatformChannelHandler { "/synthetic" }
        assertEquals(
            DispatchResult.NotImplemented,
            handler.dispatch("unknownCapability", null),
        )
    }

    @Test
    fun emitSystemEventForwardsDeclaredEventsAndIgnoresUnknownOrDetached() {
        val handler = PlatformChannelHandler { "/synthetic" }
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
