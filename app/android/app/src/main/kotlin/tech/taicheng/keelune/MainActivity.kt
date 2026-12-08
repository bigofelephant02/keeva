package tech.taicheng.keelune

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private var channelHandler: PlatformChannelHandler? = null
    private var ioExecutor: ExecutorService? = null
    private var clipboardController: ClipboardController? = null
    private var systemEventMonitor: SystemEventMonitor? = null
    private var webAuth: AndroidWebAuth? = null
    private var pendingPickerCallback: ((Uri?) -> Unit)? = null
    private var pendingPhotoCallback: ((Uri?) -> Unit)? = null
    private var pendingCameraPermissionCallback: ((Boolean) -> Unit)? = null
    private var pendingCameraCaptureCallback: ((Int, Intent?) -> Unit)? = null

    private val pickerLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { activityResult ->
        val callback = pendingPickerCallback
        pendingPickerCallback = null
        val uri = if (activityResult.resultCode == Activity.RESULT_OK) {
            activityResult.data?.data
        } else {
            null
        }
        callback?.invoke(uri)
    }

    private val photoPickerLauncher = registerForActivityResult(
        ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        val callback = pendingPhotoCallback
        pendingPhotoCallback = null
        callback?.invoke(uri)
    }

    private val cameraPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        val callback = pendingCameraPermissionCallback
        pendingCameraPermissionCallback = null
        callback?.invoke(granted)
    }

    private val cameraCaptureLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { activityResult ->
        val callback = pendingCameraCaptureCallback
        pendingCameraCaptureCallback = null
        callback?.invoke(activityResult.resultCode, activityResult.data)
    }

    private external fun nativeInitTlsVerifier(context: Context)

    override fun onCreate(savedInstanceState: Bundle?) {
        System.loadLibrary("keelune_facade")
        nativeInitTlsVerifier(applicationContext)
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        releaseHostResources()

        val executor = Executors.newSingleThreadExecutor()
        val safService = SafFileService(
            contentResolver = contentResolver,
            executor = executor,
            pickerLauncher = ::launchDocumentPicker,
        )
        val secureStore = AndroidSecureStore(
            activity = this,
            supportDirProvider = { noBackupFilesDir },
        )
        val clipboard = ClipboardController(applicationContext)
        val externalUrl = AndroidExternalUrlOpener(applicationContext)
        val webAuthAdapter = AndroidWebAuth(AndroidCustomTabsBackend(this))
        val imageCapture = AndroidImageCaptureService(
            context = applicationContext,
            contentResolver = contentResolver,
            executor = executor,
            photoPickerLauncher = ::launchPhotoPicker,
            cameraPermissionLauncher = ::requestCameraPermission,
            cameraCaptureLauncher = ::launchCameraCapture,
        )

        val handler = PlatformChannelHandler(
            supportDirectoryProvider = { noBackupFilesDir.absolutePath },
            filePort = safService,
            secureStorePort = secureStore,
            clipboardPort = clipboard,
            externalUrlPort = externalUrl,
            imageCapturePort = imageCapture,
            webAuthPort = webAuthAdapter,
        )
        val monitor = SystemEventMonitor(applicationContext) { eventName ->
            handler.emitSystemEvent(eventName)
        }

        ioExecutor = executor
        clipboardController = clipboard
        channelHandler = handler
        systemEventMonitor = monitor
        webAuth = webAuthAdapter

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler(handler)
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(handler)
    }

    private fun launchDocumentPicker(intent: Intent, onUri: (Uri?) -> Unit) {
        if (pendingPickerCallback != null) {
            onUri(null)
            return
        }
        pendingPickerCallback = onUri
        try {
            pickerLauncher.launch(intent)
        } catch (error: Throwable) {
            pendingPickerCallback = null
            throw error
        }
    }

    private fun launchPhotoPicker(onUri: (Uri?) -> Unit) {
        if (pendingPhotoCallback != null) {
            onUri(null)
            return
        }
        pendingPhotoCallback = onUri
        try {
            photoPickerLauncher.launch(
                PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
            )
        } catch (_: Throwable) {
            pendingPhotoCallback = null
            onUri(null)
        }
    }

    private fun requestCameraPermission(onResult: (Boolean) -> Unit) {
        if (pendingCameraPermissionCallback != null) {
            onResult(false)
            return
        }
        pendingCameraPermissionCallback = onResult
        try {
            cameraPermissionLauncher.launch(Manifest.permission.CAMERA)
        } catch (_: Throwable) {
            pendingCameraPermissionCallback = null
            onResult(false)
        }
    }

    private fun launchCameraCapture(intent: Intent, onResult: (Int, Intent?) -> Unit) {
        if (pendingCameraCaptureCallback != null) {
            onResult(Activity.RESULT_CANCELED, null)
            return
        }
        pendingCameraCaptureCallback = onResult
        try {
            cameraCaptureLauncher.launch(intent)
        } catch (_: Throwable) {
            pendingCameraCaptureCallback = null
            onResult(Activity.RESULT_CANCELED, null)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == Intent.ACTION_VIEW) {
            webAuth?.onNewIntent(intent.dataString)
        }
    }

    override fun onPause() {
        webAuth?.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        webAuth?.onResume()
        val keyguard = getSystemService(KeyguardManager::class.java)
        systemEventMonitor?.onResume(keyguard?.isDeviceLocked == true)
    }

    override fun onStop() {
        systemEventMonitor?.onStop()
        super.onStop()
    }

    override fun onDestroy() {
        releaseHostResources()
        super.onDestroy()
    }

    private fun releaseHostResources() {
        webAuth?.close()
        webAuth = null
        pendingPickerCallback?.invoke(null)
        pendingPickerCallback = null
        pendingPhotoCallback?.invoke(null)
        pendingPhotoCallback = null
        pendingCameraPermissionCallback?.invoke(false)
        pendingCameraPermissionCallback = null
        pendingCameraCaptureCallback?.invoke(Activity.RESULT_CANCELED, null)
        pendingCameraCaptureCallback = null
        CameraCaptureResultStore.clearAll()
        systemEventMonitor?.close()
        systemEventMonitor = null
        clipboardController?.close()
        clipboardController = null
        ioExecutor?.shutdown()
        ioExecutor = null
        channelHandler = null
    }

    companion object {
        private const val METHOD_CHANNEL = "keelune/platform"
        private const val EVENT_CHANNEL = "keelune/platform/events"
    }
}
