package tech.taicheng.keeva

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.app.KeyguardManager
import android.content.Intent
import android.os.Bundle
import android.view.animation.DecelerateInterpolator
import androidx.activity.enableEdgeToEdge
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterFragmentActivity() {
    private val results = ActivityResultBridge(this, withMedia = true)
    private val host = AndroidHostWiring(this)
    private val splashGate = LaunchSplashGate()
    private val uiDisplayListener = object : FlutterUiDisplayListener {
        override fun onFlutterUiDisplayed() {
            splashGate.onFlutterUiDisplayed()
        }

        override fun onFlutterUiNoLongerDisplayed() {
            splashGate.onFlutterUiNoLongerDisplayed()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val splashScreen = installSplashScreen()
        splashScreen.setKeepOnScreenCondition { splashGate.shouldKeepOnScreen() }
        splashScreen.setOnExitAnimationListener { splashViewProvider ->
            val removed = AtomicBoolean(false)
            fun removeOnce() {
                if (removed.compareAndSet(false, true)) {
                    splashViewProvider.remove()
                }
            }
            splashViewProvider.view.animate()
                .alpha(0f)
                .setDuration(140L)
                .setInterpolator(DecelerateInterpolator())
                .setListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: Animator) {
                        removeOnce()
                    }

                    override fun onAnimationCancel(animation: Animator) {
                        removeOnce()
                    }
                })
                .start()
        }
        SystemAutofillNative.preloadAsync(applicationContext)
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        WindowSecurity.applySecureFlag(this)
        AndroidPlatformHost.shared?.attachActivity(this, results, hasMedia = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        splashGate.syncInitialDisplayState(flutterEngine.renderer.isDisplayingFlutterUi)
        flutterEngine.renderer.addIsDisplayingFlutterUiListener(uiDisplayListener)
        host.install(flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        flutterEngine.renderer.removeIsDisplayingFlutterUiListener(uiDisplayListener)
        host.detachChannels()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == Intent.ACTION_VIEW) {
            AndroidPlatformHost.shared?.onWebAuthNewIntent(this, intent.dataString)
        }
    }

    override fun onPause() {
        AndroidPlatformHost.shared?.onWebAuthPause(this)
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        AndroidPlatformHost.shared?.onWebAuthResume(this)
        val keyguard = getSystemService(KeyguardManager::class.java)
        AndroidPlatformHost.shared?.onMainActivityResumed(keyguard?.isDeviceLocked == true)
    }

    override fun onStop() {
        AndroidPlatformHost.shared?.onMainActivityStopped()
        super.onStop()
    }

    override fun onDestroy() {
        AndroidPlatformHost.shared?.detachActivity(this)
        host.release()
        super.onDestroy()
    }
}
