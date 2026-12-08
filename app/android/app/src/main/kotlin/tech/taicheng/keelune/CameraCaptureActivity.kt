package tech.taicheng.keelune

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.ImageFormat
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Bundle
import android.os.SystemClock
import android.util.Size
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.Surface
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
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
import androidx.core.view.WindowInsetsCompat
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.hypot
import kotlin.math.roundToInt

class CameraCaptureActivity : ComponentActivity() {
    private lateinit var previewView: PreviewView
    private lateinit var overlayView: CameraScannerOverlayView
    private lateinit var topBar: FrameLayout
    private lateinit var cancelButton: ImageButton
    private lateinit var torchButton: ImageButton
    private lateinit var torchIcon: TorchIconDrawable
    private lateinit var captionContainer: LinearLayout
    private lateinit var bottomBar: FrameLayout
    private lateinit var shutterButton: CameraShutterButtonView

    private var activeCamera: Camera? = null
    private var previewUseCase: Preview? = null
    private var imageCapture: ImageCapture? = null
    private var imageAnalysis: ImageAnalysis? = null
    private var captureExecutor: ExecutorService? = null
    private var analysisExecutor: ExecutorService? = null

    private var maxEdgePx: Int = 0
    private var maxBytes: Long = 0L
    private var resultToken: String = ""
    private var torchEnabled: Boolean = false

    private val captureGate = FrameCaptureGate()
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

        captureExecutor = Executors.newSingleThreadExecutor()
        analysisExecutor = Executors.newSingleThreadExecutor()
        buildUi()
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
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val rotation = display?.rotation ?: Surface.ROTATION_0
        previewUseCase?.targetRotation = rotation
        imageCapture?.targetRotation = rotation
        imageAnalysis?.targetRotation = rotation
        rootRequestApplyInsets()
    }

    private fun rootRequestApplyInsets() {
        if (::topBar.isInitialized) {
            ViewCompat.requestApplyInsets(topBar)
        }
    }

    private fun buildUi() {
        val density = resources.displayMetrics.density
        fun dp(value: Float): Int = (value * density).roundToInt()

        val pillSizePx = dp(44f)
        val shutterSizePx = dp(72f)
        val topPadBasePx = dp(12f)
        val sidePadBasePx = dp(16f)
        val bottomPadBasePx = dp(24f)
        val captionTopGapPx = dp(20f)
        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop.toFloat()

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        previewView = PreviewView(this).apply {
            scaleType = PreviewView.ScaleType.FILL_CENTER
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            var downX = 0f
            var downY = 0f
            setOnTouchListener { view, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        downX = event.x
                        downY = event.y
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        if (hypot(event.x - downX, event.y - downY) <= touchSlop) {
                            view.performClick()
                            triggerTapToFocus(event.x, event.y)
                        }
                        true
                    }
                    else -> false
                }
            }
        }
        root.addView(previewView)

        overlayView = CameraScannerOverlayView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        root.addView(overlayView)

        captionContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(24f), 0, dp(24f), 0)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.CENTER_HORIZONTAL,
            )
        }
        val primaryCaption = TextView(this).apply {
            text = "将二维码放入框内自动采集"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            gravity = Gravity.CENTER
            setShadowLayer(dp(3f).toFloat(), 0f, dp(1f).toFloat(), 0x80000000.toInt())
        }
        val subCaption = TextView(this).apply {
            text = "也可点击下方快门手动采集"
            setTextColor(0xB3FFFFFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = Typeface.create("sans-serif", Typeface.NORMAL)
            gravity = Gravity.CENTER
            setShadowLayer(dp(3f).toFloat(), 0f, dp(1f).toFloat(), 0x80000000.toInt())
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(6f)
            }
        }
        captionContainer.addView(primaryCaption)
        captionContainer.addView(subCaption)
        root.addView(captionContainer)

        overlayView.onCutoutBoundsChanged = { bounds ->
            val targetTop = (bounds.bottom + captionTopGapPx).roundToInt()
            val params = captionContainer.layoutParams as FrameLayout.LayoutParams
            if (params.topMargin != targetTop) {
                params.topMargin = targetTop
                captionContainer.layoutParams = params
            }
        }

        topBar = FrameLayout(this).apply {
            setPadding(sidePadBasePx, topPadBasePx, sidePadBasePx, topPadBasePx)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            )
        }

        cancelButton = ImageButton(this).apply {
            contentDescription = "取消"
            scaleType = ImageView.ScaleType.CENTER
            background = buildFrostedPillBackground(density, active = false)
            setImageDrawable(CloseIconDrawable(density))
            layoutParams = FrameLayout.LayoutParams(
                pillSizePx,
                pillSizePx,
                Gravity.START or Gravity.CENTER_VERTICAL,
            )
            setOnClickListener {
                finishCancelled()
            }
        }

        torchIcon = TorchIconDrawable(density, darkStroke = false)
        torchButton = ImageButton(this).apply {
            contentDescription = "手电筒"
            visibility = View.GONE
            scaleType = ImageView.ScaleType.CENTER
            background = buildFrostedPillBackground(density, active = false)
            setImageDrawable(torchIcon)
            layoutParams = FrameLayout.LayoutParams(
                pillSizePx,
                pillSizePx,
                Gravity.END or Gravity.CENTER_VERTICAL,
            )
            setOnClickListener {
                toggleTorch()
            }
        }

        topBar.addView(cancelButton)
        topBar.addView(torchButton)
        root.addView(topBar)

        bottomBar = FrameLayout(this).apply {
            setPadding(sidePadBasePx, dp(12f), sidePadBasePx, bottomPadBasePx)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
        }

        shutterButton = CameraShutterButtonView(this).apply {
            contentDescription = "采集"
            isEnabled = false
            layoutParams = FrameLayout.LayoutParams(
                shutterSizePx,
                shutterSizePx,
                Gravity.CENTER,
            )
            setOnClickListener {
                triggerSingleFrameCapture()
            }
        }
        bottomBar.addView(shutterButton)
        root.addView(bottomBar)

        val updateOverlaySafeZones = {
            val topBottom = topBar.bottom.takeIf { it > 0 }
                ?: (topBar.paddingTop + pillSizePx + topBar.paddingBottom)
            val captionHeight = captionContainer.height.takeIf { it > 0 } ?: dp(48f)
            val bottomHeight = (root.height - bottomBar.top).takeIf { it > 0 && root.height > 0 }
                ?: (bottomBar.paddingTop + shutterSizePx + bottomBar.paddingBottom)
            overlayView.updateReservedVerticalSpace(
                topPx = topBottom,
                bottomPx = bottomHeight + captionHeight + captionTopGapPx,
            )
        }

        topBar.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> updateOverlaySafeZones() }
        bottomBar.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> updateOverlaySafeZones() }
        captionContainer.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> updateOverlaySafeZones() }

        ViewCompat.setOnApplyWindowInsetsListener(root) { _, insets ->
            val topInsets = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            val navInsets = insets.getInsets(WindowInsetsCompat.Type.systemBars())

            topBar.setPadding(
                sidePadBasePx + topInsets.left,
                topPadBasePx + topInsets.top,
                sidePadBasePx + topInsets.right,
                topPadBasePx,
            )
            captionContainer.setPadding(
                dp(24f) + navInsets.left,
                0,
                dp(24f) + navInsets.right,
                0,
            )
            bottomBar.setPadding(
                sidePadBasePx + navInsets.left,
                dp(12f),
                sidePadBasePx + navInsets.right,
                bottomPadBasePx + navInsets.bottom,
            )
            updateOverlaySafeZones()
            insets
        }

        setContentView(root)
    }

    private fun buildFrostedPillBackground(density: Float, active: Boolean): Drawable {
        val strokePx = (1f * density).roundToInt().coerceAtLeast(1)
        val base = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            if (active) {
                setColor(0xF2FFF9EC.toInt())
                setStroke(strokePx, Color.WHITE)
            } else {
                setColor(0x66000000)
                setStroke(strokePx, 0x33FFFFFF)
            }
        }
        val mask = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.WHITE)
        }
        val rippleColor = if (active) 0x33000000 else 0x40FFFFFF
        return RippleDrawable(ColorStateList.valueOf(rippleColor), base, mask)
    }

    private fun applyTorchVisualState(enabled: Boolean) {
        torchEnabled = enabled
        if (!::torchButton.isInitialized) return
        val density = resources.displayMetrics.density
        torchButton.isSelected = enabled
        torchButton.background = buildFrostedPillBackground(density, active = enabled)
        torchIcon.setDarkStroke(enabled)
        ViewCompat.setStateDescription(torchButton, if (enabled) "已开启" else "已关闭")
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
                val initialRotation = display?.rotation ?: Surface.ROTATION_0
                val preview = Preview.Builder()
                    .setTargetRotation(initialRotation)
                    .build()
                    .also {
                        it.surfaceProvider = previewView.surfaceProvider
                    }
                val capture = ImageCapture.Builder()
                    .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                    .setTargetRotation(initialRotation)
                    .build()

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

                val analysisExec = analysisExecutor
                if (analysisExec != null) {
                    analysis.setAnalyzer(analysisExec, ::analyzePreviewFrame)
                }

                cameraProvider.unbindAll()
                val boundCamera = try {
                    cameraProvider.bindToLifecycle(this, selector, preview, capture, analysis)
                } catch (_: IllegalArgumentException) {
                    analysis.clearAnalyzer()
                    cameraProvider.bindToLifecycle(this, selector, preview, capture)
                }

                activeCamera = boundCamera
                previewUseCase = preview
                imageCapture = capture
                imageAnalysis = analysis
                shutterButton.isEnabled = true

                if (boundCamera.cameraInfo.hasFlashUnit()) {
                    torchButton.visibility = View.VISIBLE
                    boundCamera.cameraInfo.torchState.observe(this) { state ->
                        applyTorchVisualState(state == TorchState.ON)
                    }
                } else {
                    torchButton.visibility = View.GONE
                }
            } catch (_: Throwable) {
                finishWithError("unavailable")
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun analyzePreviewFrame(image: ImageProxy) {
        try {
            if (captureGate.isCaptured || finished.get()) {
                return
            }
            if (image.format != ImageFormat.YUV_420_888) {
                return
            }
            val yPlane = image.planes.firstOrNull() ?: return
            val buffer = yPlane.buffer
            val remaining = buffer.remaining()
            if (remaining <= 0) {
                return
            }
            val luma = ByteArray(remaining)
            try {
                buffer.get(luma)
                val pngBytes = captureGate.tryAutoCaptureFromLuma(
                    luma = luma,
                    width = image.width,
                    height = image.height,
                    rowStride = yPlane.rowStride,
                    pixelStride = yPlane.pixelStride,
                    rotationDegrees = image.imageInfo.rotationDegrees,
                    maxEdgePx = maxEdgePx,
                    maxBytes = maxBytes,
                    nowElapsedMs = SystemClock.elapsedRealtime(),
                )
                if (pngBytes != null) {
                    deliverCapturedPng(pngBytes)
                }
            } catch (error: ImageReadException) {
                if (captureGate.isCaptured) {
                    finishWithErrorOnUi(error.code)
                }
            } catch (_: Throwable) {
                if (captureGate.isCaptured) {
                    finishWithErrorOnUi("failed")
                }
            } finally {
                luma.fill(0)
            }
        } finally {
            image.close()
        }
    }

    private fun triggerSingleFrameCapture() {
        val capture = imageCapture ?: return
        val executor = captureExecutor ?: return
        if (!captureGate.tryAcquireManualCapture()) return
        imageAnalysis?.clearAnalyzer()
        shutterButton.isEnabled = false

        capture.takePicture(executor, object : ImageCapture.OnImageCapturedCallback() {
            override fun onCaptureSuccess(image: ImageProxy) {
                try {
                    val pngBytes = encodeCapturedImage(image)
                    deliverCapturedPng(pngBytes)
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

    private fun deliverCapturedPng(pngBytes: ByteArray) {
        CameraCaptureResultStore.put(resultToken, pngBytes)
        delivered = true
        runOnUiThread {
            imageAnalysis?.clearAnalyzer()
            overlayView.stopAnimations()
            shutterButton.isEnabled = false
            if (finished.compareAndSet(false, true)) {
                setResult(Activity.RESULT_OK)
                finish()
            } else {
                CameraCaptureResultStore.discard(resultToken)
            }
        }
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

private class CameraScannerOverlayView(context: Context) : View(context) {
    private val density = resources.displayMetrics.density
    private val cornerRadiusPx = 24f * density
    private val bracketArmPx = 28f * density
    private val scanHorizontalInsetPx = 18f * density
    private val scanVerticalMarginPx = 24f * density
    private val scanGlowHalfHeightPx = 8f * density
    private val focusBaseHalfSizePx = 26f * density
    private val focusCornerRadiusPx = 8f * density
    private val focusTickPx = 5f * density

    private val scrimPath = Path()
    private val cutoutClipPath = Path()
    private val bracketPath = Path()
    private val cutoutRect = RectF()
    private val focusRect = RectF()

    private val scrimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = 0x85000000.toInt() // ~52% translucent black scrim
    }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 1f * density
        color = 0x40FFFFFF // 25% translucent white cutout border
    }
    private val bracketPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 3f * density
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        color = Color.WHITE
    }
    private val scanLinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 1.5f * density
        strokeCap = Paint.Cap.ROUND
    }
    private val scanGlowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
    }
    private val focusPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 1.5f * density
        strokeCap = Paint.Cap.ROUND
        color = 0xFFFFE066.toInt()
    }

    private var topReservedPx: Int = (96f * density).roundToInt()
    private var bottomReservedPx: Int = (180f * density).roundToInt()
    private var lastGradientLeft = Float.NaN
    private var lastGradientRight = Float.NaN

    private var scanFraction: Float = 0.5f
    private var scanAnimator: ValueAnimator? = null

    private var focusVisible: Boolean = false
    private var focusX: Float = 0f
    private var focusY: Float = 0f
    private var focusScale: Float = 1f
    private var focusAlpha: Int = 0
    private var focusAnimator: ValueAnimator? = null
    private val hideFocusRunnable = Runnable {
        focusVisible = false
        invalidate()
    }

    var onCutoutBoundsChanged: ((CutoutBounds) -> Unit)? = null

    fun updateReservedVerticalSpace(topPx: Int, bottomPx: Int) {
        if (topReservedPx != topPx || bottomReservedPx != bottomPx) {
            topReservedPx = topPx
            bottomReservedPx = bottomPx
            recomputeCutout()
            invalidate()
        }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        recomputeCutout()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        startScanAnimatorIfAllowed()
    }

    override fun onDetachedFromWindow() {
        stopAnimations()
        super.onDetachedFromWindow()
    }

    fun stopAnimations() {
        removeCallbacks(hideFocusRunnable)
        scanAnimator?.cancel()
        scanAnimator = null
        focusAnimator?.cancel()
        focusAnimator = null
    }

    private fun startScanAnimatorIfAllowed() {
        if (!ValueAnimator.areAnimatorsEnabled()) {
            scanAnimator?.cancel()
            scanAnimator = null
            return
        }
        if (scanAnimator?.isRunning == true) return
        scanAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 2400L
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener { anim ->
                scanFraction = anim.animatedValue as Float
                invalidate()
            }
            start()
        }
    }

    fun showFocusIndicator(x: Float, y: Float) {
        removeCallbacks(hideFocusRunnable)
        focusAnimator?.cancel()
        focusX = x
        focusY = y
        focusVisible = true

        if (!ValueAnimator.areAnimatorsEnabled()) {
            focusScale = 1f
            focusAlpha = 235
            invalidate()
            postDelayed(hideFocusRunnable, 650L)
            return
        }

        focusAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 900L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                val t = anim.animatedValue as Float
                focusScale = if (t < 0.22f) {
                    1.28f - (t / 0.22f) * 0.28f
                } else {
                    1f
                }
                focusAlpha = when {
                    t < 0.15f -> (120 + (t / 0.15f) * 125f).roundToInt().coerceIn(0, 245)
                    t < 0.72f -> 245
                    else -> ((1f - (t - 0.72f) / 0.28f) * 245f).roundToInt().coerceIn(0, 245)
                }
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    focusVisible = false
                    invalidate()
                }
            })
            start()
        }
    }

    private fun recomputeCutout() {
        if (width <= 0 || height <= 0) return
        val bounds = computeViewfinderCutoutBounds(
            viewWidthPx = width,
            viewHeightPx = height,
            density = density,
            topReservedPx = topReservedPx,
            bottomReservedPx = bottomReservedPx,
        )
        cutoutRect.set(bounds.left, bounds.top, bounds.right, bounds.bottom)

        val r = minOf(cornerRadiusPx, cutoutRect.width() / 2f, cutoutRect.height() / 2f)
        val arm = minOf(maxOf(bracketArmPx, r), cutoutRect.width() / 2f, cutoutRect.height() / 2f)

        scrimPath.reset()
        scrimPath.fillType = Path.FillType.EVEN_ODD
        scrimPath.addRect(0f, 0f, width.toFloat(), height.toFloat(), Path.Direction.CW)
        scrimPath.addRoundRect(cutoutRect, r, r, Path.Direction.CW)

        cutoutClipPath.reset()
        cutoutClipPath.addRoundRect(cutoutRect, r, r, Path.Direction.CW)

        val l = cutoutRect.left
        val t = cutoutRect.top
        val ri = cutoutRect.right
        val b = cutoutRect.bottom
        val d = 2f * r

        bracketPath.reset()
        // Top-left corner
        bracketPath.moveTo(l, t + arm)
        bracketPath.lineTo(l, t + r)
        bracketPath.arcTo(l, t, l + d, t + d, 180f, 90f, false)
        bracketPath.lineTo(l + arm, t)

        // Top-right corner
        bracketPath.moveTo(ri - arm, t)
        bracketPath.lineTo(ri - r, t)
        bracketPath.arcTo(ri - d, t, ri, t + d, 270f, 90f, false)
        bracketPath.lineTo(ri, t + arm)

        // Bottom-right corner
        bracketPath.moveTo(ri, b - arm)
        bracketPath.lineTo(ri, b - r)
        bracketPath.arcTo(ri - d, b - d, ri, b, 0f, 90f, false)
        bracketPath.lineTo(ri - arm, b)

        // Bottom-left corner
        bracketPath.moveTo(l + arm, b)
        bracketPath.lineTo(l + r, b)
        bracketPath.arcTo(l, b - d, l + d, b, 90f, 90f, false)
        bracketPath.lineTo(l, b - arm)

        val gradLeft = l + scanHorizontalInsetPx
        val gradRight = ri - scanHorizontalInsetPx
        if (gradRight > gradLeft && (gradLeft != lastGradientLeft || gradRight != lastGradientRight)) {
            lastGradientLeft = gradLeft
            lastGradientRight = gradRight
            scanLinePaint.shader = LinearGradient(
                gradLeft,
                0f,
                gradRight,
                0f,
                intArrayOf(0x00FFFFFF, 0x8CFFFFFF.toInt(), 0x00FFFFFF),
                floatArrayOf(0f, 0.5f, 1f),
                Shader.TileMode.CLAMP,
            )
            scanGlowPaint.shader = LinearGradient(
                gradLeft,
                0f,
                gradRight,
                0f,
                intArrayOf(0x00FFFFFF, 0x1EFFFFFF, 0x00FFFFFF),
                floatArrayOf(0f, 0.5f, 1f),
                Shader.TileMode.CLAMP,
            )
        }

        onCutoutBoundsChanged?.invoke(bounds)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (cutoutRect.isEmpty) return

        val r = minOf(cornerRadiusPx, cutoutRect.width() / 2f, cutoutRect.height() / 2f)
        canvas.drawPath(scrimPath, scrimPaint)
        canvas.drawRoundRect(cutoutRect, r, r, borderPaint)

        if (ValueAnimator.areAnimatorsEnabled() && scanAnimator?.isRunning == true) {
            val minY = cutoutRect.top + scanVerticalMarginPx
            val maxY = cutoutRect.bottom - scanVerticalMarginPx
            val lineLeft = cutoutRect.left + scanHorizontalInsetPx
            val lineRight = cutoutRect.right - scanHorizontalInsetPx
            if (maxY > minY && lineRight > lineLeft) {
                val y = minY + (maxY - minY) * scanFraction
                canvas.save()
                canvas.clipPath(cutoutClipPath)
                canvas.drawRect(
                    lineLeft,
                    y - scanGlowHalfHeightPx,
                    lineRight,
                    y + scanGlowHalfHeightPx,
                    scanGlowPaint,
                )
                canvas.drawLine(lineLeft, y, lineRight, y, scanLinePaint)
                canvas.restore()
            }
        }

        canvas.drawPath(bracketPath, bracketPaint)

        if (focusVisible && focusAlpha > 0) {
            val half = focusBaseHalfSizePx * focusScale
            focusRect.set(focusX - half, focusY - half, focusX + half, focusY + half)
            focusPaint.alpha = focusAlpha
            canvas.drawRoundRect(focusRect, focusCornerRadiusPx, focusCornerRadiusPx, focusPaint)
            // Subtle iOS-style inner midpoint ticks
            canvas.drawLine(focusX, focusRect.top, focusX, focusRect.top + focusTickPx, focusPaint)
            canvas.drawLine(focusX, focusRect.bottom - focusTickPx, focusX, focusRect.bottom, focusPaint)
            canvas.drawLine(focusRect.left, focusY, focusRect.left + focusTickPx, focusY, focusPaint)
            canvas.drawLine(focusRect.right - focusTickPx, focusY, focusRect.right, focusY, focusPaint)
        }
    }
}

private class CameraShutterButtonView(context: Context) : View(context) {
    private val density = resources.displayMetrics.density
    private val ringStrokePx = 3f * density
    private val innerDiameterRatio = 58f / 72f

    private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = ringStrokePx
        color = Color.WHITE
    }
    private val discPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = Color.WHITE
    }

    private var innerScale: Float = 1f
    private var pressAnimator: ValueAnimator? = null

    init {
        isClickable = true
        isFocusable = true
    }

    override fun setEnabled(enabled: Boolean) {
        super.setEnabled(enabled)
        invalidate()
    }

    override fun setPressed(pressed: Boolean) {
        val changed = isPressed != pressed
        super.setPressed(pressed)
        if (changed) {
            animateInnerDisc(pressed)
        }
    }

    private fun animateInnerDisc(pressed: Boolean) {
        pressAnimator?.cancel()
        val target = if (pressed && isEnabled) 0.88f else 1f
        if (!ValueAnimator.areAnimatorsEnabled()) {
            innerScale = target
            invalidate()
            return
        }
        pressAnimator = ValueAnimator.ofFloat(innerScale, target).apply {
            duration = if (pressed) 90L else 140L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                innerScale = anim.animatedValue as Float
                invalidate()
            }
            start()
        }
    }

    override fun onDetachedFromWindow() {
        pressAnimator?.cancel()
        pressAnimator = null
        super.onDetachedFromWindow()
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.className = Button::class.java.name
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val cx = width / 2f
        val cy = height / 2f
        val outerRadius = (minOf(width, height) / 2f) - ringStrokePx / 2f
        if (outerRadius <= 0f) return

        val baseAlpha = if (isEnabled) 255 else 102
        ringPaint.alpha = baseAlpha
        discPaint.alpha = if (isPressed && isEnabled) 220 else baseAlpha

        canvas.drawCircle(cx, cy, outerRadius, ringPaint)
        val innerRadius = (minOf(width, height) * innerDiameterRatio / 2f) * innerScale
        canvas.drawCircle(cx, cy, innerRadius, discPaint)
    }
}

private class CloseIconDrawable(density: Float) : Drawable() {
    private val halfSpanPx = 6.5f * density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f * density
        strokeCap = Paint.Cap.ROUND
        color = Color.WHITE
    }

    override fun draw(canvas: Canvas) {
        val cx = bounds.exactCenterX()
        val cy = bounds.exactCenterY()
        canvas.drawLine(cx - halfSpanPx, cy - halfSpanPx, cx + halfSpanPx, cy + halfSpanPx, paint)
        canvas.drawLine(cx + halfSpanPx, cy - halfSpanPx, cx - halfSpanPx, cy + halfSpanPx, paint)
    }

    override fun setAlpha(alpha: Int) {
        paint.alpha = alpha
        invalidateSelf()
    }

    override fun setColorFilter(colorFilter: ColorFilter?) {
        paint.colorFilter = colorFilter
        invalidateSelf()
    }

    @Deprecated("Deprecated in Drawable")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}

private class TorchIconDrawable(
    private val density: Float,
    darkStroke: Boolean,
) : Drawable() {
    private val boltPath = Path()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL_AND_STROKE
        strokeWidth = 1.1f * density
        strokeJoin = Paint.Join.ROUND
        strokeCap = Paint.Cap.ROUND
        color = if (darkStroke) 0xFF1C1C1E.toInt() else Color.WHITE
    }

    fun setDarkStroke(dark: Boolean) {
        paint.color = if (dark) 0xFF1C1C1E.toInt() else Color.WHITE
        invalidateSelf()
    }

    override fun draw(canvas: Canvas) {
        val cx = bounds.exactCenterX()
        val cy = bounds.exactCenterY()
        val u = density
        boltPath.reset()
        boltPath.moveTo(cx + 1.5f * u, cy - 9.0f * u)
        boltPath.lineTo(cx - 5.5f * u, cy + 1.0f * u)
        boltPath.lineTo(cx - 0.5f * u, cy + 1.0f * u)
        boltPath.lineTo(cx - 1.5f * u, cy + 9.0f * u)
        boltPath.lineTo(cx + 5.5f * u, cy - 1.0f * u)
        boltPath.lineTo(cx + 0.5f * u, cy - 1.0f * u)
        boltPath.close()
        canvas.drawPath(boltPath, paint)
    }

    override fun setAlpha(alpha: Int) {
        paint.alpha = alpha
        invalidateSelf()
    }

    override fun setColorFilter(colorFilter: ColorFilter?) {
        paint.colorFilter = colorFilter
        invalidateSelf()
    }

    @Deprecated("Deprecated in Drawable")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}
