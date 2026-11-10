package dev.keeplune.keeplune

import android.os.Build
import android.os.Bundle
import android.graphics.Color
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

class MainActivity : FlutterActivity() {
    private var contentActions: ContentActions? = null
    private var documents: VaultDocuments? = null
    private var sessionLockEvents: SessionLockEvents? = null
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        engine.platformViewsController.registry.registerViewFactory(
            "dev.keeplune/android-secure-input",
            SecureInputFactory(engine.dartExecutor.binaryMessenger),
        )
        contentActions = ContentActions(this, io.flutter.plugin.common.MethodChannel(engine.dartExecutor.binaryMessenger, "dev.keeplune/content"))
        documents = VaultDocuments(this, io.flutter.plugin.common.MethodChannel(engine.dartExecutor.binaryMessenger, "dev.keeplune/documents"))
        sessionLockEvents = SessionLockEvents(
            applicationContext,
            EventChannel(engine.dartExecutor.binaryMessenger, "dev.keeplune/session-lock"),
        )
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        sessionLockEvents?.dispose()
        sessionLockEvents = null
        super.cleanUpFlutterEngine(engine)
    }

    override fun onResume() {
        super.onResume()
        contentActions?.clearExpired()
        sessionLockEvents?.reportIfLocked()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) contentActions?.clearExpired()
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (documents?.onResult(requestCode, resultCode, data) != true) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= 29) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
    }
}
