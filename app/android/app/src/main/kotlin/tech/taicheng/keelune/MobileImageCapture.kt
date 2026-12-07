package tech.taicheng.keelune

import android.Manifest
import android.app.Activity
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.content.ContextCompat
import java.util.UUID
import java.util.concurrent.ExecutorService

internal interface ImageCapturePort {
    fun pickPhotoImage(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    )

    fun captureCameraImage(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    )

    fun clipboardReadImage(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    )
}

internal object CameraCaptureResultStore {
    private val pendingResults = HashMap<String, ByteArray>()

    @Synchronized
    fun put(token: String, bytes: ByteArray) {
        pendingResults.put(token, bytes)?.fill(0)
    }

    @Synchronized
    fun take(token: String): ByteArray? = pendingResults.remove(token)

    @Synchronized
    fun discard(token: String) {
        pendingResults.remove(token)?.fill(0)
    }

    @Synchronized
    fun clearAll() {
        for (bytes in pendingResults.values) {
            bytes.fill(0)
        }
        pendingResults.clear()
    }
}

internal class AndroidImageCaptureService(
    private val context: Context,
    private val contentResolver: ContentResolver,
    private val executor: ExecutorService,
    private val photoPickerLauncher: ((Uri?) -> Unit) -> Unit,
    private val cameraPermissionLauncher: ((Boolean) -> Unit) -> Unit,
    private val cameraCaptureLauncher: (Intent, (Int, Intent?) -> Unit) -> Unit,
) : ImageCapturePort {
    override fun pickPhotoImage(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    ) {
        if (maxEdgePx <= 0 || maxBytes <= 0L) {
            callback(Result.failure(ImageReadException("failed")))
            return
        }
        photoPickerLauncher { uri ->
            if (uri == null) {
                callback(Result.failure(ImageReadException("cancelled")))
                return@photoPickerLauncher
            }
            executor.execute {
                val result = runCatching {
                    readImageUriToBoundedPng(
                        contentResolver = contentResolver,
                        uri = uri,
                        maxEdgePx = maxEdgePx,
                        maxBytes = maxBytes,
                        emptyOnNotFound = false,
                        allowDownscale = true,
                    )
                }.recoverCatching { error ->
                    throw mapImageReadError(error, emptyOnNotFound = false)
                }
                callback(result)
            }
        }
    }

    override fun captureCameraImage(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    ) {
        if (maxEdgePx <= 0 || maxBytes <= 0L) {
            callback(Result.failure(ImageReadException("failed")))
            return
        }
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
            callback(Result.failure(ImageReadException("unavailable")))
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.CAMERA,
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            launchCameraActivity(maxEdgePx, maxBytes, callback)
        } else {
            cameraPermissionLauncher { accepted ->
                if (!accepted) {
                    callback(Result.failure(ImageReadException("permissionDenied")))
                } else {
                    launchCameraActivity(maxEdgePx, maxBytes, callback)
                }
            }
        }
    }

    private fun launchCameraActivity(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    ) {
        val token = UUID.randomUUID().toString()
        val intent = Intent(context, CameraCaptureActivity::class.java).apply {
            putExtra(CameraCaptureActivity.EXTRA_MAX_EDGE_PX, maxEdgePx)
            putExtra(CameraCaptureActivity.EXTRA_MAX_BYTES, maxBytes)
            putExtra(CameraCaptureActivity.EXTRA_RESULT_TOKEN, token)
        }
        cameraCaptureLauncher(intent) { resultCode, data ->
            if (resultCode == Activity.RESULT_OK) {
                val bytes = CameraCaptureResultStore.take(token)
                if (bytes != null) {
                    callback(Result.success(bytes))
                } else {
                    callback(Result.failure(ImageReadException("failed")))
                }
            } else {
                CameraCaptureResultStore.discard(token)
                val explicitCode = data?.getStringExtra(CameraCaptureActivity.EXTRA_ERROR_CODE)
                val code = when {
                    !explicitCode.isNullOrEmpty() -> explicitCode
                    resultCode == Activity.RESULT_CANCELED -> "cancelled"
                    else -> "failed"
                }
                callback(Result.failure(ImageReadException(code)))
            }
        }
    }

    override fun clipboardReadImage(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    ) {
        if (maxEdgePx <= 0 || maxBytes <= 0L) {
            callback(Result.failure(ImageReadException("failed")))
            return
        }
        executor.execute {
            val result = runCatching {
                val clipboard = context.getSystemService(ClipboardManager::class.java)
                    ?: throw ImageReadException("unavailable")
                val clip = clipboard.primaryClip
                    ?: throw ImageReadException("empty")
                if (clip.itemCount <= 0) {
                    throw ImageReadException("empty")
                }
                val description = clip.description
                val uri = findImageUri(clip.itemCount, description) { index ->
                    clip.getItemAt(index)?.uri
                } ?: throw ImageReadException("empty")
                readImageUriToBoundedPng(
                    contentResolver = contentResolver,
                    uri = uri,
                    maxEdgePx = maxEdgePx,
                    maxBytes = maxBytes,
                    emptyOnNotFound = true,
                    allowDownscale = false,
                )
            }.recoverCatching { error ->
                throw mapImageReadError(error, emptyOnNotFound = true)
            }
            callback(result)
        }
    }

    private fun findImageUri(
        itemCount: Int,
        description: ClipDescription?,
        uriAt: (Int) -> Uri?,
    ): Uri? {
        val descriptionHasImage = description != null && (0 until description.mimeTypeCount).any { idx ->
            description.getMimeType(idx)?.startsWith("image/") == true
        }
        for (index in 0 until itemCount) {
            val uri = uriAt(index) ?: continue
            val resolvedMime = contentResolver.getType(uri)
            if (resolvedMime?.startsWith("image/") == true) {
                return uri
            }
            if (resolvedMime == null && descriptionHasImage) {
                return uri
            }
        }
        return null
    }
}
