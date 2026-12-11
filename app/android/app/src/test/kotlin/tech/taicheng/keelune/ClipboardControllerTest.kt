package tech.taicheng.keelune

import org.junit.Assert.assertEquals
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

        assertEquals(ClipboardClearResult.CLEARED, controller.clearIfToken(concealedToken))
        assertEquals(1, driver.clearCalls)
        assertEquals(null, driver.currentText)

        // Second clear with same token must return OWNER_CHANGED without calling clear again.
        assertEquals(ClipboardClearResult.OWNER_CHANGED, controller.clearIfToken(concealedToken))
        assertEquals(1, driver.clearCalls)

        val plainToken = controller.write("synthetic-plain", concealed = false)
        assertEquals(false, driver.currentConcealed)
        assertEquals(ClipboardClearResult.CLEARED, controller.clearIfToken(plainToken))
        assertEquals(2, driver.clearCalls)
    }

    @Test
    fun asyncOwnClipChangedNotificationDoesNotInvalidateActiveToken() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = false)
        val controller = ClipboardController(driver)

        val token = controller.write("synthetic-async", concealed = true)
        driver.flushPendingListener()

        assertEquals(ClipboardClearResult.CLEARED, controller.clearIfToken(token))
        assertEquals(1, driver.clearCalls)
    }

    @Test
    fun externalClipChangeInvalidatesToken() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val token = controller.write("synthetic-one", concealed = true)
        driver.simulateExternalWrite("other-app-text", notifyListener = true)

        assertEquals(ClipboardClearResult.OWNER_CHANGED, controller.clearIfToken(token))
        assertEquals(0, driver.clearCalls)
    }

    @Test
    fun timestampMismatchWithoutListenerDetectsOwnerChangedWithoutClearing() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val token = controller.write("synthetic-one", concealed = true)
        driver.simulateExternalWrite("silent-external-write", notifyListener = false)

        assertEquals(ClipboardClearResult.OWNER_CHANGED, controller.clearIfToken(token))
        assertEquals(0, driver.clearCalls)
        assertEquals("silent-external-write", driver.currentText)
    }

    @Test
    fun unreadableBackgroundClipboardReturnsFailedWithoutClearing() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val token = controller.write("synthetic-secret", concealed = true)

        // Null description in background (Android 10+ background restriction) -> FAILED, no clear.
        driver.simulateBackgroundUnreadable = true
        assertEquals(ClipboardClearResult.FAILED, controller.clearIfToken(token))
        assertEquals(0, driver.clearCalls)
        assertEquals("synthetic-secret", driver.currentText)

        // SecurityException reading description -> FAILED, no clear.
        driver.simulateBackgroundUnreadable = false
        driver.readTimestampError = SecurityException("background")
        assertEquals(ClipboardClearResult.FAILED, controller.clearIfToken(token))
        assertEquals(0, driver.clearCalls)

        // Once foreground returns and timestamp is readable, clear succeeds.
        driver.readTimestampError = null
        assertEquals(ClipboardClearResult.CLEARED, controller.clearIfToken(token))
        assertEquals(1, driver.clearCalls)
    }

    @Test
    fun clearPrimaryClipExceptionReturnsFailed() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val token = controller.write("synthetic-secret", concealed = true)
        driver.clearError = SecurityException("cannot clear")

        assertEquals(ClipboardClearResult.FAILED, controller.clearIfToken(token))
    }

    @Test
    fun secondWriteInvalidatesFirstToken() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        val firstToken = controller.write("synthetic-one", concealed = true)
        val secondToken = controller.write("synthetic-two", concealed = true)
        assertNotEquals(firstToken, secondToken)

        assertEquals(ClipboardClearResult.OWNER_CHANGED, controller.clearIfToken(firstToken))
        assertEquals(0, driver.clearCalls)

        assertEquals(ClipboardClearResult.CLEARED, controller.clearIfToken(secondToken))
        assertEquals(1, driver.clearCalls)
    }

    @Test
    fun emptyTokenReturnsFailedWithoutClearing() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        controller.write("synthetic", concealed = true)
        assertEquals(ClipboardClearResult.FAILED, controller.clearIfToken(""))
        assertEquals(0, driver.clearCalls)
        assertEquals("synthetic", driver.currentText)
    }

    @Test
    fun unknownTokenReturnsOwnerChanged() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        val controller = ClipboardController(driver)

        controller.write("synthetic", concealed = true)
        assertEquals(ClipboardClearResult.OWNER_CHANGED, controller.clearIfToken("stale-token"))
        assertEquals(0, driver.clearCalls)
    }

    @Test
    fun coalescedOwnWritesDoNotSwallowSubsequentExternalWrite() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = false)
        val controller = ClipboardController(driver)

        controller.write("synthetic-one", concealed = true)
        val secondToken = controller.write("synthetic-two", concealed = true)
        // Android coalesces back-to-back writes into a single clip-changed callback.
        driver.flushPendingListener(maxCount = 1)

        // A later external write must still invalidate active ownership immediately.
        driver.simulateExternalWrite("other-app", notifyListener = true)
        driver.simulateBackgroundUnreadable = true

        assertEquals(ClipboardClearResult.OWNER_CHANGED, controller.clearIfToken(secondToken))
        assertEquals(0, driver.clearCalls)
    }

    @Test
    fun processClipboardReturnsSingleSharedInstance() {
        val driver = FakeClipboardDriver(fireListenerSynchronously = true)
        var factoryCalls = 0
        val holder = SharedClipboardHolder {
            factoryCalls += 1
            ClipboardController(driver)
        }
        val first = holder.getOrCreate()
        val second = holder.getOrCreate()
        assertTrue(first === second)
        assertEquals(1, factoryCalls)
    }

    private class FakeClipboardDriver(
        private val fireListenerSynchronously: Boolean,
    ) : ClipboardDriver {
        var currentText: String? = null
        var currentConcealed: Boolean? = null
        var clearCalls = 0
        var simulateBackgroundUnreadable = false
        var readTimestampError: Throwable? = null
        var clearError: Throwable? = null
        private var timestampSeq = 100L
        private var currentTimestamp: Long? = null
        private var listener: (() -> Unit)? = null
        private var pendingNotifications = 0

        override fun setPrimaryClip(text: String, concealed: Boolean): Long? {
            currentText = text
            currentConcealed = concealed
            val ts = ++timestampSeq
            currentTimestamp = ts
            if (fireListenerSynchronously) {
                listener?.invoke()
            } else {
                pendingNotifications += 1
            }
            return ts
        }

        override fun currentClipTimestamp(): Long? {
            readTimestampError?.let { throw it }
            if (simulateBackgroundUnreadable) return null
            return currentTimestamp
        }

        override fun clearPrimaryClip() {
            clearError?.let { throw it }
            clearCalls += 1
            currentText = null
            currentConcealed = null
            currentTimestamp = null
        }

        override fun setOnPrimaryClipChangedListener(listener: () -> Unit) {
            this.listener = listener
        }

        fun flushPendingListener(maxCount: Int = Int.MAX_VALUE) {
            var remaining = maxCount
            while (pendingNotifications > 0 && remaining > 0) {
                pendingNotifications -= 1
                remaining -= 1
                listener?.invoke()
            }
        }

        fun simulateExternalWrite(text: String, notifyListener: Boolean) {
            currentText = text
            currentConcealed = false
            currentTimestamp = ++timestampSeq
            if (notifyListener) {
                listener?.invoke()
            }
        }
    }
}
