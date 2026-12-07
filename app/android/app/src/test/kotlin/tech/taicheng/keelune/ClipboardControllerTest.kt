package tech.taicheng.keelune

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ClipboardControllerTest {
    @Test
    fun writePropagatesConcealedFlagAndMatchingTokenClears() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val concealedToken = controller.write("synthetic-secret", concealed = true)
        assertTrue(concealedToken.isNotEmpty())
        assertEquals("synthetic-secret", driver.currentText)
        assertEquals(true, driver.currentConcealed)

        assertTrue(controller.clearIfToken(concealedToken))
        assertEquals(1, driver.clearCalls)
        assertEquals(null, driver.currentText)

        // Second clear with same token must return false without calling clear again.
        assertFalse(controller.clearIfToken(concealedToken))
        assertEquals(1, driver.clearCalls)

        val plainToken = controller.write("synthetic-plain", concealed = false)
        assertEquals(false, driver.currentConcealed)
        assertTrue(controller.clearIfToken(plainToken))
        assertEquals(2, driver.clearCalls)
    }

    @Test
    fun asyncOwnClipChangedNotificationDoesNotInvalidateActiveToken() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = false)
        val controller = ClipboardController(driver)

        val token = controller.write("synthetic-async", concealed = true)
        driver.flushPendingListener()

        assertTrue(controller.clearIfToken(token))
        assertEquals(1, driver.clearCalls)
    }

    @Test
    fun externalClipChangeInvalidatesToken() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val token = controller.write("synthetic-one", concealed = true)
        driver.simulateExternalWrite("other-app-text")

        assertFalse(controller.clearIfToken(token))
        assertEquals(0, driver.clearCalls)
    }

    @Test
    fun secondWriteInvalidatesFirstToken() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val firstToken = controller.write("synthetic-one", concealed = true)
        val secondToken = controller.write("synthetic-two", concealed = true)
        assertNotEquals(firstToken, secondToken)

        assertFalse(controller.clearIfToken(firstToken))
        assertEquals(0, driver.clearCalls)

        assertTrue(controller.clearIfToken(secondToken))
        assertEquals(1, driver.clearCalls)
    }

    @Test
    fun emptyOrUnknownTokenReturnsFalse() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        controller.write("synthetic", concealed = true)
        assertFalse(controller.clearIfToken(""))
        assertFalse(controller.clearIfToken("stale-token"))
        assertEquals(0, driver.clearCalls)
    }

    private class FakeClipboardDriver(
        private val fireListenerSynchronously: Boolean,
    ) : ClipboardDriver {
        var currentText: String? = null
        var currentConcealed: Boolean? = null
        var clearCalls = 0
        private var listener: (() -> Unit)? = null
        private var pendingNotifications = 0

        override fun setPrimaryClip(text: String, concealed: Boolean) {
            currentText = text
            currentConcealed = concealed
            if (fireListenerSynchronously) {
                listener?.invoke()
            } else {
                pendingNotifications += 1
            }
        }

        override fun clearPrimaryClip() {
            clearCalls += 1
            currentText = null
            currentConcealed = null
        }

        override fun setOnPrimaryClipChangedListener(listener: () -> Unit) {
            this.listener = listener
        }

        fun flushPendingListener() {
            while (pendingNotifications > 0) {
                pendingNotifications -= 1
                listener?.invoke()
            }
        }

        fun simulateExternalWrite(text: String) {
            currentText = text
            currentConcealed = false
            listener?.invoke()
        }
    }
}
