package tech.taicheng.keeva

import androidx.fragment.app.FragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Host wiring shared by MainActivity and AutofillActivity for the `keeva/system_fill` channel.
 * Platform operations run through process-scoped [AndroidPlatformHost] over JNI.
 */
internal class AndroidHostWiring(
    private val activity: FragmentActivity,
    private val sessionPort: SystemFillSessionPort? = null,
) {
    private var attachedMessenger: BinaryMessenger? = null
    private var fillChannel: MethodChannel? = null
    private val fillNotifier = SystemFillNotifier()

    fun install(flutterEngine: FlutterEngine) {
        release()
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        ChannelOwnerRegistry.shared.claim(messenger, this)
        attachedMessenger = messenger

        val channel = MethodChannel(messenger, SystemFillBridgeHandler.CHANNEL)
        channel.setMethodCallHandler(
            SystemFillBridgeHandler.forActivity(activity, sessionPort),
        )
        fillChannel = channel
        fillNotifier.attach(channel)
    }

    fun notifyPendingFillRequestChanged(onAck: ((Boolean) -> Unit)? = null) {
        fillNotifier.notifyPendingFillRequestChanged(onAck)
    }

    /** Detaches the channel while the engine is still alive (engine teardown). */
    fun detachChannels() {
        fillNotifier.detach()
        val messenger = attachedMessenger
        val stillOwner = messenger != null && ChannelOwnerRegistry.shared.releaseIfOwner(messenger, this)
        if (stillOwner) {
            fillChannel?.setMethodCallHandler(null)
        }
        attachedMessenger = null
        fillChannel = null
    }

    fun release() {
        detachChannels()
    }
}
