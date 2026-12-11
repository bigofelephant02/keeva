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
import android.os.Handler
import android.os.Looper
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

internal fun interface ImageStreamSource {
    fun readBoundedPng(
        maxEdgePx: Int,
        maxBytes: Long,
        emptyOnNotFound: Boolean,
        allowDownscale: Boolean,
    ): ByteArray
}

internal class AndroidImageCaptureService internal constructor(
    private val context: Context,
    private val executor: ExecutorService,
    private val photoSourceLauncher: ((ImageStreamSource?) -> Unit) -> Unit,
    private val cameraPermissionLauncher: ((Boolean) -> Unit) -> Unit,
    private val cameraCaptureLauncher: (Intent, (Int, Intent?) -> Unit) -> Unit,
    private val mainPoster: (Runnable) -> Unit = defaultMainPoster(),
    private val clipboardUriReader: (ContentResolver, Uri, Int, Long, Boolean, Boolean) -> ByteArray = ::readImageUriToBoundedPng,
    private val contentResolver: ContentResolver? = null,
) : ImageCapturePort {
    constructor(
        context: Context,
        contentResolver: ContentResolver,
        executor: ExecutorService,
        photoPickerLauncher: ((Uri?) -> Unit) -> Unit,
        cameraPermissionLauncher: ((Boolean) -> Unit) -> Unit,
        cameraCaptureLauncher: (Intent, (Int, Intent?) -> Unit) -> Unit,
        mainPoster: (Runnable) -> Unit = defaultMainPoster(),
    ) : this(
        context = context,
        executor = executor,
        photoSourceLauncher = { onSource ->
            photoPickerLauncher { uri ->
                if (uri == null) {
                    onSource(null)
                } else {
                    onSource(
                        ImageStreamSource { maxEdgePx, maxBytes, emptyOnNotFound, allowDownscale ->
                            readImageUriToBoundedPng(
                                contentResolver = contentResolver,
                                uri = uri,
                                maxEdgePx = maxEdgePx,
                                maxBytes = maxBytes,
                                emptyOnNotFound = emptyOnNotFound,
                                allowDownscale = allowDownscale,
                            )
                        },
                    )
                }
            }
        },
        cameraPermissionLauncher = cameraPermissionLauncher,
        cameraCaptureLauncher = cameraCaptureLauncher,
        mainPoster = mainPoster,
        contentResolver = contentResolver,
    )

    private fun <T> deliver(callback: (Result<T>) -> Unit, result: Result<T>) {
        // MethodChannel.Result must be completed on the main thread.
        mainPoster(Runnable { callback(result) })
    }

    override fun pickPhotoImage(
        maxEdgePx: Int,
        maxBytes: Long,
        callback: (Result<ByteArray>) -> Unit,
    ) {
        if (maxEdgePx <= 0 || maxBytes <= 0L) {
            callback(Result.failure(ImageReadException("failed")))
            return
        }
        photoSourceLauncher { source ->
            if (source == null) {
                callback(Result.failure(ImageReadException("cancelled")))
                return@photoSourceLauncher
            }
            executor.execute {
                val result = runCatching {
                    source.readBoundedPng(
                        maxEdgePx,
                        maxBytes,
                        false,
                        false,
                    )
                }.recoverCatching { error ->
                    throw mapImageReadError(error, emptyOnNotFound = false)
                }
                deliver(callback, result)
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
        // ClipboardManager is read on the main thread; only the decode runs on the executor.
        mainPoster(Runnable {
            val resolver = contentResolver
            if (resolver == null) {
                callback(Result.failure(ImageReadException("unavailable")))
                return@Runnable
            }
            val uri = try {
                val clipboard = context.getSystemService(ClipboardManager::class.java)
                    ?: throw ImageReadException("unavailable")
                val clip = clipboard.primaryClip
                    ?: throw ImageReadException("empty")
                if (clip.itemCount <= 0) {
                    throw ImageReadException("empty")
                }
                findImageUri(resolver, clip.itemCount, clip.description) { index ->
                    clip.getItemAt(index)?.uri
                } ?: throw ImageReadException("empty")
            } catch (error: ImageReadException) {
                callback(Result.failure(error))
                return@Runnable
            } catch (error: RuntimeException) {
                callback(Result.failure(mapImageReadError(error, emptyOnNotFound = true)))
                return@Runnable
            }
            executor.execute {
                val result = runCatching {
                    clipboardUriReader(
                        resolver,
                        uri,
                        maxEdgePx,
                        maxBytes,
                        true,
                        false,
                    )
                }.recoverCatching { error ->
                    throw mapImageReadError(error, emptyOnNotFound = true)
                }
                deliver(callback, result)
            }
        })
    }

    private fun findImageUri(
        resolver: ContentResolver,
        itemCount: Int,
        description: ClipDescription?,
        uriAt: (Int) -> Uri?,
    ): Uri? {
        val descriptionHasImage = description != null && (0 until description.mimeTypeCount).any { idx ->
            description.getMimeType(idx)?.startsWith("image/") == true
        }
        for (index in 0 until itemCount) {
            val uri = uriAt(index) ?: continue
            val resolvedMime = resolver.getType(uri)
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

private fun defaultMainPoster(): (Runnable) -> Unit {
    val handler = Handler(Looper.getMainLooper())
    return { runnable -> handler.post(runnable) }
}
