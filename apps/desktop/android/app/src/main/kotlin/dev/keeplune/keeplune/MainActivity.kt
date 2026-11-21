package dev.keeplune.keeplune

import android.os.Build
import android.os.Bundle
import android.graphics.Color
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.IdentityHashMap

class MainActivity : FlutterActivity() {
    private companion object {
        // Engine attachment callbacks run on the main thread.
        private val channelOwners = IdentityHashMap<FlutterEngine, MainActivity>()
    }

    private var lockEvents: EventChannel? = null
    private var documents: VaultDocuments? = null
    private var contentActions: ContentActions? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        channelOwners.put(engine, this)?.closeChannels()
        val messenger = engine.dartExecutor.binaryMessenger
        // TODO: Bind native secure input when its revocable clipboard is available.
        lockEvents = SystemLockEvents.bind(messenger)
        contentActions = ContentActions(this, MethodChannel(messenger, "dev.keeplune/content"))
        documents = VaultDocuments(this, MethodChannel(messenger, "dev.keeplune/documents"))
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        if (channelOwners[engine] === this) {
            channelOwners.remove(engine)
            closeChannels()
        }
        super.cleanUpFlutterEngine(engine)
    }

    private fun closeChannels() {
        documents?.close()
        documents = null
        contentActions?.close()
        contentActions = null
        lockEvents?.let(SystemLockEvents::unbind)
        lockEvents = null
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
