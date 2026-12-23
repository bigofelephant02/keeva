package tech.taicheng.keeva

import android.app.KeyguardManager
import android.content.Intent
import android.os.Bundle
import androidx.activity.enableEdgeToEdge
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener

class MainActivity : FlutterFragmentActivity() {
    private val results = ActivityResultBridge(this, withMedia = true)
    private val host = AndroidHostWiring(this, results, fullHost = true)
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
            splashViewProvider.remove()
        }
        SystemAutofillNative.preloadAsync(applicationContext)
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        WindowSecurity.applySecureFlag(this)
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
            host.webAuth?.onNewIntent(intent.dataString)
        }
    }

    override fun onPause() {
        host.webAuth?.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        host.webAuth?.onResume()
        val keyguard = getSystemService(KeyguardManager::class.java)
        host.systemEventMonitor?.onResume(keyguard?.isDeviceLocked == true)
    }

    override fun onStop() {
        host.systemEventMonitor?.onStop()
        super.onStop()
    }

    override fun onDestroy() {
        host.release()
        super.onDestroy()
    }
}
