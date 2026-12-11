package tech.taicheng.keelune

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.ImageFormat
import android.os.Bundle
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import android.view.View
import android.view.WindowManager
import android.widget.ImageButton
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.TorchState
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class CameraCaptureActivity : ComponentActivity() {
    private lateinit var previewView: PreviewView
    private lateinit var overlayView: CameraScannerOverlayView
    private lateinit var torchButton: ImageButton
    private lateinit var torchIcon: TorchIconDrawable

    private var activeCamera: Camera? = null
    private var imageAnalysis: ImageAnalysis? = null
    private var analysisExecutor: ExecutorService? = null

    private var maxEdgePx: Int = 0
    private var maxBytes: Long = 0L
    private var resultToken: String = ""
    private var torchEnabled: Boolean = false

    private val captureGate = FrameCaptureGate()
    private val frameScratch = LumaFrameScratch()
    private val finished = AtomicBoolean(false)
    @Volatile
    private var delivered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)
        configureImmersiveWindow()

        onBackPressedDispatcher.addCallback(
            this,
            object : OnBackPressedCallback(true) {
                override fun handleOnBackPressed() {
                    finishCancelled()
                }
            },
        )

        maxEdgePx = intent.getIntExtra(EXTRA_MAX_EDGE_PX, 0)
        maxBytes = intent.getLongExtra(EXTRA_MAX_BYTES, 0L)
        resultToken = intent.getStringExtra(EXTRA_RESULT_TOKEN) ?: ""
        if (maxEdgePx <= 0 || maxBytes <= 0L || resultToken.isEmpty()) {
            finishWithError("failed")
            return
        }

        val executor = Executors.newSingleThreadExecutor()
        analysisExecutor = executor
        executor.execute { SystemAutofillNative.ensureLoaded(applicationContext) }
        val refs = buildCameraCaptureViewRefs(
            context = this,
            onTapToFocus = ::triggerTapToFocus,
            onCancel = ::finishCancelled,
            onToggleTorch = ::toggleTorch,
        )
        previewView = refs.previewView
        overlayView = refs.overlayView
        torchButton = refs.torchButton
        torchIcon = refs.torchIcon
        setContentView(refs.root)
        startCamera()
    }

    private fun configureImmersiveWindow() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
        WindowSecurity.applySecureFlag(this)
    }

    private fun applyTorchVisualState(enabled: Boolean) {
        torchEnabled = enabled
        if (!::torchButton.isInitialized) return
        val density = resources.displayMetrics.density
        torchButton.isSelected = enabled
        torchButton.background = buildFrostedPillBackground(density, active = enabled)
        torchIcon.setDarkStroke(enabled)
        ViewCompat.setStateDescription(
            torchButton,
            getString(if (enabled) R.string.camera_torch_on else R.string.camera_torch_off),
        )
    }

    private fun toggleTorch() {
        val cam = activeCamera ?: return
        if (!cam.cameraInfo.hasFlashUnit()) return
        val next = !torchEnabled
        applyTorchVisualState(next)
        cam.cameraControl.enableTorch(next)
    }

    private fun triggerTapToFocus(x: Float, y: Float) {
        val cam = activeCamera ?: return
        if (captureGate.isCaptured || finished.get()) return
        val point = previewView.meteringPointFactory.createPoint(x, y)
        val action = FocusMeteringAction.Builder(
            point,
            FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE,
        )
            .setAutoCancelDuration(3, TimeUnit.SECONDS)
            .build()
        cam.cameraControl.startFocusAndMetering(action)
        overlayView.showFocusIndicator(x, y)
    }

    private fun startCamera() {
        val providerFuture = ProcessCameraProvider.getInstance(this)
        providerFuture.addListener({
            if (isFinishing || isDestroyed) return@addListener
            try {
                bindCameraUseCases(providerFuture.get())
            } catch (_: Throwable) {
                finishWithError("unavailable")
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun bindCameraUseCases(cameraProvider: ProcessCameraProvider) {
        val selector = when {
            cameraProvider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA) -> CameraSelector.DEFAULT_BACK_CAMERA
            cameraProvider.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA) -> CameraSelector.DEFAULT_FRONT_CAMERA
            else -> {
                finishWithError("unavailable")
                return
            }
        }
        val initialRotation = display?.rotation ?: Surface.ROTATION_0
        val preview = Preview.Builder()
            .setTargetRotation(initialRotation)
            .build()
            .also { it.surfaceProvider = previewView.surfaceProvider }

        val preferredAnalysisEdge = maxEdgePx.coerceIn(1280, 1920)
        val preferredAnalysisShort = (preferredAnalysisEdge * 3 / 4).coerceAtLeast(720)
        val resolutionSelector = ResolutionSelector.Builder()
            .setResolutionStrategy(
                ResolutionStrategy(
                    Size(preferredAnalysisEdge, preferredAnalysisShort),
                    ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER,
                ),
            )
            .build()
        val analysis = ImageAnalysis.Builder()
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
            .setResolutionSelector(resolutionSelector)
            .setTargetRotation(initialRotation)
            .build()

        analysisExecutor?.let { analysis.setAnalyzer(it, ::analyzePreviewFrame) }
        cameraProvider.unbindAll()
        val boundCamera = cameraProvider.bindToLifecycle(this, selector, preview, analysis)

        activeCamera = boundCamera
        imageAnalysis = analysis
        if (boundCamera.cameraInfo.hasFlashUnit()) {
            torchButton.visibility = View.VISIBLE
            boundCamera.cameraInfo.torchState.observe(this) { state ->
                applyTorchVisualState(state == TorchState.ON)
            }
        } else {
            torchButton.visibility = View.GONE
        }
    }

    private fun analyzePreviewFrame(image: ImageProxy) {
        try {
            if (captureGate.isCaptured || finished.get()) {
                return
            }
            if (image.format != ImageFormat.YUV_420_888) {
                return
            }
            // Throttle before touching pixel data: skipped frames allocate and copy nothing.
            if (!captureGate.acquireAnalysisSlot(SystemClock.elapsedRealtime())) {
                return
            }
            val yPlane = image.planes.firstOrNull() ?: return
            val buffer = yPlane.buffer
            val luma = copyBoundedYPlane(
                width = image.width,
                height = image.height,
                rowStride = yPlane.rowStride,
                pixelStride = yPlane.pixelStride,
                remaining = buffer.remaining(),
                scratch = frameScratch,
            ) { dst ->
                buffer.get(dst)
            } ?: return
            try {
                val pngBytes = captureGate.captureFromAcquiredSlot(
                    luma = luma,
                    width = image.width,
                    height = image.height,
                    rowStride = yPlane.rowStride,
                    pixelStride = yPlane.pixelStride,
                    rotationDegrees = image.imageInfo.rotationDegrees,
                    maxEdgePx = maxEdgePx,
                    maxBytes = maxBytes,
                    scratch = frameScratch,
                )
                if (pngBytes != null) {
                    deliverCapturedPng(pngBytes)
                }
            } catch (error: ImageReadException) {
                finishWithErrorOnUi(error.code)
            } catch (_: Throwable) {
                finishWithErrorOnUi("failed")
            } finally {
                luma.fill(0)
            }
        } finally {
            image.close()
        }
    }

    private fun deliverCapturedPng(pngBytes: ByteArray) {
        CameraCaptureResultStore.put(resultToken, pngBytes)
        delivered = true
        runOnUiThread {
            imageAnalysis?.clearAnalyzer()
            overlayView.stopAnimations()
            if (finished.compareAndSet(false, true)) {
                setResult(Activity.RESULT_OK)
                finish()
            } else {
                CameraCaptureResultStore.discard(resultToken)
            }
        }
    }

    private fun finishCancelled() {
        if (!finished.compareAndSet(false, true)) return
        imageAnalysis?.clearAnalyzer()
        overlayView.stopAnimations()
        CameraCaptureResultStore.discard(resultToken)
        setResult(
            Activity.RESULT_CANCELED,
            Intent().putExtra(EXTRA_ERROR_CODE, "cancelled"),
        )
        finish()
    }

    private fun finishWithError(code: String) {
        if (!finished.compareAndSet(false, true)) return
        if (::overlayView.isInitialized) {
            overlayView.stopAnimations()
        }
        imageAnalysis?.clearAnalyzer()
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
        if (::overlayView.isInitialized) {
            overlayView.stopAnimations()
        }
        imageAnalysis?.clearAnalyzer()
        imageAnalysis = null
        analysisExecutor?.shutdown()
        analysisExecutor = null
        frameScratch.clear()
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
