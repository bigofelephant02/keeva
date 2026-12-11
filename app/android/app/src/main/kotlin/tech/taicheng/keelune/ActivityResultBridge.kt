package tech.taicheng.keelune

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts

/**
 * Activity-result launchers and their pending callbacks. Construct as a property of the
 * activity (launchers must be registered before the activity starts). Media launchers
 * (photo picker, camera permission, camera capture) exist only when [withMedia] is true.
 */
internal class ActivityResultBridge(
    activity: ComponentActivity,
    withMedia: Boolean,
) {
    private var pendingPicker: ((Uri?) -> Unit)? = null
    private var pendingPhoto: ((Uri?) -> Unit)? = null
    private var pendingCameraPermission: ((Boolean) -> Unit)? = null
    private var pendingCameraCapture: ((Int, Intent?) -> Unit)? = null

    private val pickerLauncher = activity.registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { activityResult ->
        val callback = pendingPicker
        pendingPicker = null
        val uri = if (activityResult.resultCode == Activity.RESULT_OK) {
            activityResult.data?.data
        } else {
            null
        }
        callback?.invoke(uri)
    }

    private val photoLauncher: ActivityResultLauncher<PickVisualMediaRequest>? =
        if (withMedia) {
            activity.registerForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
                val callback = pendingPhoto
                pendingPhoto = null
                callback?.invoke(uri)
            }
        } else {
            null
        }

    private val cameraPermissionLauncher: ActivityResultLauncher<String>? =
        if (withMedia) {
            activity.registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
                val callback = pendingCameraPermission
                pendingCameraPermission = null
                callback?.invoke(granted)
            }
        } else {
            null
        }

    private val cameraCaptureLauncher: ActivityResultLauncher<Intent>? =
        if (withMedia) {
            activity.registerForActivityResult(
                ActivityResultContracts.StartActivityForResult(),
            ) { activityResult ->
                val callback = pendingCameraCapture
                pendingCameraCapture = null
                callback?.invoke(activityResult.resultCode, activityResult.data)
            }
        } else {
            null
        }

    fun launchDocumentPicker(intent: Intent, onUri: (Uri?) -> Unit) {
        if (pendingPicker != null) {
            onUri(null)
            return
        }
        pendingPicker = onUri
        try {
            pickerLauncher.launch(intent)
        } catch (error: RuntimeException) {
            pendingPicker = null
            throw error
        }
    }

    fun launchPhotoPicker(onUri: (Uri?) -> Unit) {
        val launcher = photoLauncher
        if (launcher == null || pendingPhoto != null) {
            onUri(null)
            return
        }
        pendingPhoto = onUri
        try {
            launcher.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        } catch (_: RuntimeException) {
            pendingPhoto = null
            onUri(null)
        }
    }

    fun requestCameraPermission(onResult: (Boolean) -> Unit) {
        val launcher = cameraPermissionLauncher
        if (launcher == null || pendingCameraPermission != null) {
            onResult(false)
            return
        }
        pendingCameraPermission = onResult
        try {
            launcher.launch(Manifest.permission.CAMERA)
        } catch (_: RuntimeException) {
            pendingCameraPermission = null
            onResult(false)
        }
    }

    fun launchCameraCapture(intent: Intent, onResult: (Int, Intent?) -> Unit) {
        val launcher = cameraCaptureLauncher
        if (launcher == null || pendingCameraCapture != null) {
            onResult(Activity.RESULT_CANCELED, null)
            return
        }
        pendingCameraCapture = onResult
        try {
            launcher.launch(intent)
        } catch (_: RuntimeException) {
            pendingCameraCapture = null
            onResult(Activity.RESULT_CANCELED, null)
        }
    }

    /** Completes every pending callback as cancelled. */
    fun cancelPending() {
        pendingPicker?.invoke(null)
        pendingPicker = null
        pendingPhoto?.invoke(null)
        pendingPhoto = null
        pendingCameraPermission?.invoke(false)
        pendingCameraPermission = null
        pendingCameraCapture?.invoke(Activity.RESULT_CANCELED, null)
        pendingCameraCapture = null
    }
}
