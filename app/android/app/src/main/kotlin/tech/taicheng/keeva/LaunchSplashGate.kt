package tech.taicheng.keeva

import android.os.SystemClock

internal class LaunchSplashGate(
    private val maxHoldMs: Long = DEFAULT_MAX_HOLD_MS,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
) {
    private val createdAtMs: Long = clock()
    private var flutterUiDisplayed: Boolean = false

    fun syncInitialDisplayState(alreadyDisplaying: Boolean) {
        if (alreadyDisplaying) {
            flutterUiDisplayed = true
        }
    }

    fun onFlutterUiDisplayed() {
        flutterUiDisplayed = true
    }

    fun onFlutterUiNoLongerDisplayed() {
        // Cold-start splash is one-shot; never re-arm once released.
    }

    fun shouldKeepOnScreen(): Boolean {
        if (flutterUiDisplayed) return false
        return (clock() - createdAtMs) < maxHoldMs
    }

    companion object {
        const val DEFAULT_MAX_HOLD_MS: Long = 5_000L
    }
}
