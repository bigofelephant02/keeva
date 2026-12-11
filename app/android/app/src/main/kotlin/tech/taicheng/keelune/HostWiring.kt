package tech.taicheng.keelune

import androidx.fragment.app.FragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Host wiring shared by MainActivity and AutofillActivity: ports, channel handler,
 * channels, and teardown. [fullHost] adds Custom Tabs web auth, camera/photo import
 * and the system event monitor; the autofill host reports those ports as unsupported.
 */
internal class AndroidHostWiring(
    private val activity: FragmentActivity,
    private val results: ActivityResultBridge,
    private val fullHost: Boolean,
    private val sessionPort: SystemFillSessionPort? = null,
    private val notifier: StateChangeNotifier = StateChangeNotifier.shared,
) {
    var webAuth: AndroidWebAuth? = null
        private set
    var systemEventMonitor: SystemEventMonitor? = null
        private set

    private var handler: PlatformChannelHandler? = null
    private var safExecutor: ExecutorService? = null
    private var imageExecutor: ExecutorService? = null
    private var secureStore: AndroidSecureStore? = null
    private var attachedMessenger: BinaryMessenger? = null
    private var channels: List<MethodChannel> = emptyList()
    private val fillNotifier = SystemFillNotifier()
    private var eventChannel: EventChannel? = null

    fun install(flutterEngine: FlutterEngine) {
        release()
        val appContext = activity.applicationContext
        val safExec = Executors.newFixedThreadPool(SAF_EXECUTOR_THREADS)
        val imageExec = if (fullHost) Executors.newSingleThreadExecutor() else null
        val channelHandler = createChannelHandler(appContext, safExec, imageExec)
        notifier.register(channelHandler)

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        ChannelOwnerRegistry.shared.claim(messenger, this)
        attachedMessenger = messenger

        val platformChannel = MethodChannel(messenger, METHOD_CHANNEL)
        platformChannel.setMethodCallHandler(channelHandler)
        val events = EventChannel(messenger, EVENT_CHANNEL)
        events.setStreamHandler(channelHandler)
        val fillChannel = MethodChannel(messenger, SystemFillBridgeHandler.CHANNEL)
        fillChannel.setMethodCallHandler(
            SystemFillBridgeHandler.forActivity(activity, sessionPort),
        )
        channels = listOf(platformChannel, fillChannel)
        fillNotifier.attach(fillChannel)
        eventChannel = events
    }

    private fun createChannelHandler(
        appContext: android.content.Context,
        safExec: ExecutorService,
        imageExec: ExecutorService?,
    ): PlatformChannelHandler {
        val safService = SafFileService(
            contentResolver = activity.contentResolver,
            executor = safExec,
            pickerLauncher = results::launchDocumentPicker,
        )
        val store = AndroidSecureStore(
            activity = activity,
            supportDirProvider = { activity.noBackupFilesDir },
        )
        val clipboard = SharedClipboardHolder.shared(appContext)
        val externalUrl = AndroidExternalUrlOpener(appContext)
        val webAuthAdapter = if (fullHost) {
            AndroidWebAuth(AndroidCustomTabsBackend(activity))
        } else {
            null
        }
        val imageCapture = if (fullHost && imageExec != null) {
            AndroidImageCaptureService(
                context = appContext,
                contentResolver = activity.contentResolver,
                executor = imageExec,
                photoPickerLauncher = results::launchPhotoPicker,
                cameraPermissionLauncher = results::requestCameraPermission,
                cameraCaptureLauncher = results::launchCameraCapture,
            )
        } else {
            null
        }
        val channelHandler = PlatformChannelHandler(
            supportDirectoryProvider = { activity.noBackupFilesDir.absolutePath },
            filePort = safService,
            secureStorePort = store,
            clipboardPort = clipboard,
            externalUrlPort = externalUrl,
            imageCapturePort = imageCapture,
            webAuthPort = webAuthAdapter,
            stateNotifier = notifier,
        )

        safExecutor = safExec
        imageExecutor = imageExec
        secureStore = store
        handler = channelHandler
        webAuth = webAuthAdapter
        if (fullHost) {
            systemEventMonitor = SystemEventMonitor(appContext) { eventName ->
                channelHandler.emitSystemEvent(eventName)
            }
        }
        return channelHandler
    }

    fun notifyPendingFillRequestChanged(onAck: ((Boolean) -> Unit)? = null) {
        fillNotifier.notifyPendingFillRequestChanged(onAck)
    }

    /** Detaches the channels while the engine is still alive (engine teardown). */
    fun detachChannels() {
        fillNotifier.detach()
        val messenger = attachedMessenger
        val stillOwner = messenger != null && ChannelOwnerRegistry.shared.releaseIfOwner(messenger, this)
        if (stillOwner) {
            channels.forEach { it.setMethodCallHandler(null) }
            eventChannel?.setStreamHandler(null)
        }
        attachedMessenger = null
        channels = emptyList()
        eventChannel = null
    }

    fun release() {
        detachChannels()
        handler?.let(notifier::unregister)
        handler = null
        webAuth?.close()
        webAuth = null
        results.cancelPending()
        if (fullHost) {
            CameraCaptureResultStore.clearAll()
        }
        systemEventMonitor?.close()
        systemEventMonitor = null
        secureStore?.close()
        secureStore = null
        safExecutor?.shutdown()
        safExecutor = null
        imageExecutor?.shutdown()
        imageExecutor = null
    }

    companion object {
        const val METHOD_CHANNEL = "keelune/platform"
        const val EVENT_CHANNEL = "keelune/platform/events"
        private const val SAF_EXECUTOR_THREADS = 3
    }
}
