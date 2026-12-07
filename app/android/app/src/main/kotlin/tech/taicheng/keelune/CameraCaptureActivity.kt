package tech.taicheng.keelune

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Color
import android.graphics.ImageFormat
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class CameraCaptureActivity : ComponentActivity() {
    private lateinit var previewView: PreviewView
    private lateinit var captureButton: Button
    private lateinit var cancelButton: Button

    private var imageCapture: ImageCapture? = null
    private var captureExecutor: ExecutorService? = null
    private var maxEdgePx: Int = 0
    private var maxBytes: Long = 0L
    private var resultToken: String = ""

    private val captureStarted = AtomicBoolean(false)
    private val finished = AtomicBoolean(false)
    @Volatile
    private var delivered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }

        maxEdgePx = intent.getIntExtra(EXTRA_MAX_EDGE_PX, 0)
        maxBytes = intent.getLongExtra(EXTRA_MAX_BYTES, 0L)
        resultToken = intent.getStringExtra(EXTRA_RESULT_TOKEN) ?: ""
        if (maxEdgePx <= 0 || maxBytes <= 0L || resultToken.isEmpty()) {
            finishWithError("failed")
            return
        }

        captureExecutor = Executors.newSingleThreadExecutor()
        buildUi()
        startCamera()
    }

    private fun buildUi() {
        val density = resources.displayMetrics.density
        val padH = (24 * density).toInt()
        val padV = (20 * density).toInt()
        val gap = (16 * density).toInt()

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        previewView = PreviewView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        root.addView(previewView)

        val controlsBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setBackgroundColor(0x99000000.toInt())
            setPadding(padH, padV, padH, padV)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
        }

        cancelButton = Button(this).apply {
            text = "取消"
            isAllCaps = false
            layoutParams = LinearLayout.LayoutParams(
                0,
                LinearLayout.LayoutParams.WRAP_CONTENT,
                1f,
            ).apply {
                marginEnd = gap / 2
            }
            setOnClickListener {
                finishCancelled()
            }
        }

        captureButton = Button(this).apply {
            text = "拍摄"
            isAllCaps = false
            isEnabled = false
            layoutParams = LinearLayout.LayoutParams(
                0,
                LinearLayout.LayoutParams.WRAP_CONTENT,
                1f,
            ).apply {
                marginStart = gap / 2
            }
            setOnClickListener {
                triggerSingleFrameCapture()
            }
        }

        controlsBar.addView(cancelButton)
        controlsBar.addView(captureButton)
        root.addView(controlsBar)

        ViewCompat.setOnApplyWindowInsetsListener(controlsBar) { view, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            view.setPadding(padH + bars.left, padV, padH + bars.right, padV + bars.bottom)
            insets
        }

        setContentView(root)
    }

    private fun startCamera() {
        val providerFuture = ProcessCameraProvider.getInstance(this)
        providerFuture.addListener({
            if (isFinishing || isDestroyed) return@addListener
            try {
                val cameraProvider = providerFuture.get()
                val selector = when {
                    cameraProvider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA) ->
                        CameraSelector.DEFAULT_BACK_CAMERA
                    cameraProvider.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA) ->
                        CameraSelector.DEFAULT_FRONT_CAMERA
                    else -> {
                        finishWithError("unavailable")
                        return@addListener
                    }
                }
                val preview = Preview.Builder().build().also {
                    it.surfaceProvider = previewView.surfaceProvider
                }
                val capture = ImageCapture.Builder()
                    .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                    .build()

                cameraProvider.unbindAll()
                cameraProvider.bindToLifecycle(this, selector, preview, capture)
                imageCapture = capture
                captureButton.isEnabled = true
            } catch (_: Throwable) {
                finishWithError("unavailable")
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun triggerSingleFrameCapture() {
        val capture = imageCapture ?: return
        val executor = captureExecutor ?: return
        if (!captureStarted.compareAndSet(false, true)) return
        captureButton.isEnabled = false

        capture.takePicture(executor, object : ImageCapture.OnImageCapturedCallback() {
            override fun onCaptureSuccess(image: ImageProxy) {
                try {
                    val pngBytes = encodeCapturedImage(image)
                    CameraCaptureResultStore.put(resultToken, pngBytes)
                    delivered = true
                    runOnUiThread {
                        if (finished.compareAndSet(false, true)) {
                            setResult(Activity.RESULT_OK)
                            finish()
                        } else {
                            CameraCaptureResultStore.discard(resultToken)
                        }
                    }
                } catch (error: ImageReadException) {
                    finishWithErrorOnUi(error.code)
                } catch (_: Throwable) {
                    finishWithErrorOnUi("failed")
                } finally {
                    image.close()
                }
            }

            override fun onError(exception: ImageCaptureException) {
                finishWithErrorOnUi("failed")
            }
        })
    }

    private fun encodeCapturedImage(image: ImageProxy): ByteArray {
        val rotation = image.imageInfo.rotationDegrees
        return when (image.format) {
            ImageFormat.JPEG -> {
                val plane = image.planes.firstOrNull() ?: throw ImageReadException("failed")
                val buffer = plane.buffer
                val jpegBytes = ByteArray(buffer.remaining())
                buffer.get(jpegBytes)
                encodeGrayscalePngFromJpeg(
                    jpegBytes = jpegBytes,
                    rotationDegrees = rotation,
                    maxEdgePx = maxEdgePx,
                    maxBytes = maxBytes,
                )
            }
            ImageFormat.YUV_420_888 -> {
                val yPlane = image.planes.firstOrNull() ?: throw ImageReadException("failed")
                val buffer = yPlane.buffer
                val luma = ByteArray(buffer.remaining())
                try {
                    buffer.get(luma)
                    encodeGrayscalePngFromLuma(
                        luma = luma,
                        width = image.width,
                        height = image.height,
                        rowStride = yPlane.rowStride,
                        pixelStride = yPlane.pixelStride,
                        rotationDegrees = rotation,
                        maxEdgePx = maxEdgePx,
                        maxBytes = maxBytes,
                    )
                } finally {
                    luma.fill(0)
                }
            }
            else -> throw ImageReadException("failed")
        }
    }

    private fun finishCancelled() {
        if (!finished.compareAndSet(false, true)) return
        CameraCaptureResultStore.discard(resultToken)
        setResult(
            Activity.RESULT_CANCELED,
            Intent().putExtra(EXTRA_ERROR_CODE, "cancelled"),
        )
        finish()
    }

    private fun finishWithError(code: String) {
        if (!finished.compareAndSet(false, true)) return
        CameraCaptureResultStore.discard(resultToken)
        setResult(
            Activity.RESULT_CANCELED,
            Intent().putExtra(EXTRA_ERROR_CODE, code),
        )
        finish()
    }

    private fun finishWithErrorOnUi(code: String) {
        runOnUiThread {
            if (!isDestroyed) {
                finishWithError(code)
            }
        }
    }

    override fun onDestroy() {
        captureExecutor?.shutdown()
        captureExecutor = null
        if (!delivered && resultToken.isNotEmpty()) {
            CameraCaptureResultStore.discard(resultToken)
        }
        super.onDestroy()
    }

    companion object {
        const val EXTRA_MAX_EDGE_PX = "keelune.camera.max_edge_px"
        const val EXTRA_MAX_BYTES = "keelune.camera.max_bytes"
        const val EXTRA_RESULT_TOKEN = "keelune.camera.result_token"
        const val EXTRA_ERROR_CODE = "keelune.camera.error_code"
    }
}
