package tech.taicheng.keeva

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LaunchSplashGateTest {
    @Test
    fun holdsUntilFlutterUiDisplayedAndNeverRearms() {
        var nowMs = 1_000L
        val gate = LaunchSplashGate(maxHoldMs = 5_000L, clock = { nowMs })

        assertTrue(gate.shouldKeepOnScreen())
        nowMs = 2_500L
        assertTrue(gate.shouldKeepOnScreen())

        gate.onFlutterUiDisplayed()
        assertFalse(gate.shouldKeepOnScreen())

        gate.onFlutterUiNoLongerDisplayed()
        assertFalse(gate.shouldKeepOnScreen())
    }

    @Test
    fun syncInitialDisplayStateReleasesImmediatelyWhenAlreadyDisplaying() {
        val gate = LaunchSplashGate(maxHoldMs = 5_000L, clock = { 0L })

        gate.syncInitialDisplayState(alreadyDisplaying = true)

        assertFalse(gate.shouldKeepOnScreen())
    }

    @Test
    fun releasesWhenMaxHoldElapsed() {
        var nowMs = 100L
        val gate = LaunchSplashGate(maxHoldMs = 5_000L, clock = { nowMs })

        nowMs = 5_099L
        assertTrue(gate.shouldKeepOnScreen())

        nowMs = 5_100L
        assertFalse(gate.shouldKeepOnScreen())
    }

    @Test
    fun androidSplashConfigUsesCoreSplashscreenAndRemovesLaunchBackground() {
        val appDir = File(requireNotNull(System.getProperty("user.dir")))
        val build = File(appDir, "build.gradle.kts").readText()
        val lightStyles = File(appDir, "src/main/res/values/styles.xml").readText()
        val nightStyles = File(appDir, "src/main/res/values-night/styles.xml").readText()
        val legacyLaunchBackground = File(appDir, "src/main/res/drawable-v21/launch_background.xml")
        val splashMark = File(appDir, "src/main/res/drawable-nodpi/ic_splash_mark.png")

        assertTrue(build.contains("androidx.core:core-splashscreen:"))
        assertTrue(splashMark.isFile)
        for (styles in listOf(lightStyles, nightStyles)) {
            assertTrue(styles.contains("""<style name="LaunchTheme" parent="Theme.SplashScreen">"""))
            assertTrue(styles.contains("""<item name="windowSplashScreenBackground">"""))
            assertTrue(styles.contains("""<item name="windowSplashScreenAnimatedIcon">@drawable/ic_splash_mark</item>"""))
            assertTrue(styles.contains("""<item name="postSplashScreenTheme">@style/NormalTheme</item>"""))
        }
        assertFalse(legacyLaunchBackground.exists())
    }
}
