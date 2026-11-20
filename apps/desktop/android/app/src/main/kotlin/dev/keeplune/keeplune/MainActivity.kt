package dev.keeplune.keeplune

import android.os.Build
import android.os.Bundle
import android.graphics.Color
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var documents: VaultDocuments? = null
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        // TODO: Bind native secure input when its revocable clipboard is available.
        SystemLockEvents.bind(engine.dartExecutor.binaryMessenger)
        ContentActions(this, io.flutter.plugin.common.MethodChannel(engine.dartExecutor.binaryMessenger, "dev.keeplune/content"))
        documents?.close()
        documents = VaultDocuments(this, io.flutter.plugin.common.MethodChannel(engine.dartExecutor.binaryMessenger, "dev.keeplune/documents"))
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        documents?.close()
        documents = null
        SystemLockEvents.unbind(engine.dartExecutor.binaryMessenger)
        super.cleanUpFlutterEngine(engine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (documents?.onResult(requestCode, resultCode, data) != true) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        SystemLockEvents.start(applicationContext)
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

    override fun onResume() {
        SystemLockEvents.observeDevice(this)
        super.onResume()
    }

    override fun onStop() {
        SystemLockEvents.observeDevice(this)
        super.onStop()
    }
}
