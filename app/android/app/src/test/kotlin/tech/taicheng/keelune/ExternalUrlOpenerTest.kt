package tech.taicheng.keelune

import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExternalUrlOpenerTest {
    @Test
    fun allowsHttpAndHttpsWithNonEmptyHost() {
        val allowed = listOf(
            "https://example.invalid",
            "http://example.invalid",
            "https://sub.example.invalid:8443/path?a=1&b=2#section",
            "HTTP://EXAMPLE.INVALID/upper",
            "http://[::1]:8080/local",
        )
        for (url in allowed) {
            assertTrue("Expected allowed: $url", isAllowedExternalUrl(url))
        }
    }

    @Test
    fun rejectsUnsafeSchemesBlankAndControlCharacters() {
        val rejected = listOf(
            "",
            "   ",
            "javascript:alert(1)",
            "file:///etc/passwd",
            "content://com.example.provider/item/1",
            "intent://scan/#Intent;scheme=zxing;end",
            "ftp://example.invalid/archive",
            "mailto:user@example.invalid",
            "https://",
            "https:///missing-host",
            "https://example.invalid\n",
            "https://example.invalid/has space",
            "https://example.invalid/\u0000",
            "https:opaque",
        )
        for (url in rejected) {
            assertFalse("Expected rejected: $url", isAllowedExternalUrl(url))
        }
    }

    @Test
    fun systemEventMonitorEmitsLifecycleAndScreenBroadcastEvents() {
        val registrar = FakeBroadcastRegistrar()
        val events = mutableListOf<String>()
        val monitor = SystemEventMonitor(registrar) { events.add(it) }

        assertEquals(1, registrar.registerCount)
        assertEquals(0, registrar.unregisterCount)

        monitor.onResume(isDeviceLocked = false)
        monitor.onResume(isDeviceLocked = true)
        monitor.onStop()
        monitor.handleBroadcastAction(Intent.ACTION_SCREEN_OFF)
        monitor.handleBroadcastAction(Intent.ACTION_SCREEN_ON)
        monitor.handleBroadcastAction("android.intent.action.OTHER")

        assertEquals(
            listOf(
                "appActivated",
                "screenLocked",
                "appActivated",
                "appDeactivated",
                "screenLocked",
                "didWake",
            ),
            events,
        )

        monitor.close()
        monitor.close()
        assertEquals(1, registrar.unregisterCount)

        // Events after close are ignored cleanly.
        monitor.onResume(isDeviceLocked = true)
        monitor.onStop()
        monitor.handleBroadcastAction(Intent.ACTION_SCREEN_OFF)
        assertEquals(6, events.size)
    }

    private class FakeBroadcastRegistrar : BroadcastRegistrar {
        var registerCount = 0
        var unregisterCount = 0

        override fun register(receiver: BroadcastReceiver, filter: IntentFilter) {
            registerCount += 1
        }

        override fun unregister(receiver: BroadcastReceiver) {
            unregisterCount += 1
        }
    }
}
