package tech.taicheng.keelune

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.camera.view.PreviewView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import kotlin.math.hypot
import kotlin.math.roundToInt

internal class CameraCaptureViewRefs(
    val root: FrameLayout,
    val previewView: PreviewView,
    val overlayView: CameraScannerOverlayView,
    val torchButton: ImageButton,
    val torchIcon: TorchIconDrawable,
)

internal fun buildCameraCaptureViewRefs(
    context: Context,
    onTapToFocus: (Float, Float) -> Unit,
    onCancel: () -> Unit,
    onToggleTorch: () -> Unit,
): CameraCaptureViewRefs {
    val density = context.resources.displayMetrics.density
    val pillSizePx = (44f * density).roundToInt()
    val sidePadBasePx = (16f * density).roundToInt()
    val topPadBasePx = (12f * density).roundToInt()
    val bottomPadBasePx = (32f * density).roundToInt()
    val captionTopGapPx = (20f * density).roundToInt()

    val root = FrameLayout(context).apply {
        setBackgroundColor(Color.BLACK)
        layoutParams = ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
    }
    val previewView = buildCapturePreviewView(context, onTapToFocus)
    val overlayView = CameraScannerOverlayView(context).apply {
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    val captionContainer = buildCaptureCaption(context, density)
    val (topBar, torchButton, torchIcon) = buildCaptureTopBar(
        context = context,
        density = density,
        pillSizePx = pillSizePx,
        sidePadBasePx = sidePadBasePx,
        topPadBasePx = topPadBasePx,
        onCancel = onCancel,
        onToggleTorch = onToggleTorch,
    )

    root.addView(previewView)
    root.addView(overlayView)
    root.addView(captionContainer)
    root.addView(topBar)

    attachCaptureLayoutAndInsets(
        root = root,
        topBar = topBar,
        captionContainer = captionContainer,
        overlayView = overlayView,
        density = density,
        pillSizePx = pillSizePx,
        sidePadBasePx = sidePadBasePx,
        topPadBasePx = topPadBasePx,
        bottomPadBasePx = bottomPadBasePx,
        captionTopGapPx = captionTopGapPx,
    )

    return CameraCaptureViewRefs(
        root = root,
        previewView = previewView,
        overlayView = overlayView,
        torchButton = torchButton,
        torchIcon = torchIcon,
    )
}

private fun buildCapturePreviewView(
    context: Context,
    onTapToFocus: (Float, Float) -> Unit,
): PreviewView {
    val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
    return PreviewView(context).apply {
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
                        onTapToFocus(event.x, event.y)
                    }
                    true
                }
                else -> false
            }
        }
    }
}

private fun buildCaptureCaption(context: Context, density: Float): LinearLayout {
    val horizontalPad = (24f * density).roundToInt()
    val container = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER_HORIZONTAL
        setPadding(horizontalPad, 0, horizontalPad, 0)
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.TOP or Gravity.CENTER_HORIZONTAL,
        )
    }
    val primaryCaption = TextView(context).apply {
        text = context.getString(R.string.camera_scan_hint)
        setTextColor(Color.WHITE)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        gravity = Gravity.CENTER
        setShadowLayer(3f * density, 0f, 1f * density, 0x80000000.toInt())
    }
    container.addView(primaryCaption)
    return container
}

private fun buildCaptureTopBar(
    context: Context,
    density: Float,
    pillSizePx: Int,
    sidePadBasePx: Int,
    topPadBasePx: Int,
    onCancel: () -> Unit,
    onToggleTorch: () -> Unit,
): Triple<FrameLayout, ImageButton, TorchIconDrawable> {
    val topBar = FrameLayout(context).apply {
        setPadding(sidePadBasePx, topPadBasePx, sidePadBasePx, topPadBasePx)
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.TOP,
        )
    }
    val cancelButton = ImageButton(context).apply {
        contentDescription = context.getString(R.string.camera_cancel)
        scaleType = ImageView.ScaleType.CENTER
        setPadding(0, 0, 0, 0)
        background = buildFrostedPillBackground(density, active = false)
        setImageDrawable(CloseIconDrawable(density))
        layoutParams = FrameLayout.LayoutParams(
            pillSizePx,
            pillSizePx,
            Gravity.START or Gravity.CENTER_VERTICAL,
        )
        setOnClickListener { onCancel() }
    }
    val torchIcon = TorchIconDrawable(density, darkStroke = false)
    val torchButton = ImageButton(context).apply {
        contentDescription = context.getString(R.string.camera_torch)
        visibility = View.GONE
        scaleType = ImageView.ScaleType.CENTER
        setPadding(0, 0, 0, 0)
        background = buildFrostedPillBackground(density, active = false)
        setImageDrawable(torchIcon)
        layoutParams = FrameLayout.LayoutParams(
            pillSizePx,
            pillSizePx,
            Gravity.END or Gravity.CENTER_VERTICAL,
        )
        setOnClickListener { onToggleTorch() }
    }
    topBar.addView(cancelButton)
    topBar.addView(torchButton)
    return Triple(topBar, torchButton, torchIcon)
}

private fun attachCaptureLayoutAndInsets(
    root: FrameLayout,
    topBar: FrameLayout,
    captionContainer: LinearLayout,
    overlayView: CameraScannerOverlayView,
    density: Float,
    pillSizePx: Int,
    sidePadBasePx: Int,
    topPadBasePx: Int,
    bottomPadBasePx: Int,
    captionTopGapPx: Int,
) {
    overlayView.onCutoutBoundsChanged = { bounds ->
        val targetTop = (bounds.bottom + captionTopGapPx).roundToInt()
        val params = captionContainer.layoutParams as FrameLayout.LayoutParams
        if (params.topMargin != targetTop) {
            params.topMargin = targetTop
            captionContainer.layoutParams = params
        }
    }

    var navInsetsBottom = 0
    val updateOverlaySafeZones = {
        val topBottom = topBar.bottom.takeIf { it > 0 }
            ?: (topBar.paddingTop + pillSizePx + topBar.paddingBottom)
        val captionHeight = captionContainer.height.takeIf { it > 0 } ?: (32f * density).roundToInt()
        overlayView.updateReservedVerticalSpace(
            topPx = topBottom,
            bottomPx = captionTopGapPx + captionHeight + bottomPadBasePx + navInsetsBottom,
        )
    }

    topBar.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> updateOverlaySafeZones() }
    captionContainer.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> updateOverlaySafeZones() }

    val horizontalCaptionPad = (24f * density).roundToInt()
    ViewCompat.setOnApplyWindowInsetsListener(root) { _, insets ->
        val topInsets = insets.getInsets(
            WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
        )
        val navInsets = insets.getInsets(WindowInsetsCompat.Type.systemBars())
        navInsetsBottom = navInsets.bottom

        topBar.setPadding(
            sidePadBasePx + topInsets.left,
            topPadBasePx + topInsets.top,
            sidePadBasePx + topInsets.right,
            topPadBasePx,
        )
        captionContainer.setPadding(
            horizontalCaptionPad + navInsets.left,
            0,
            horizontalCaptionPad + navInsets.right,
            navInsets.bottom,
        )
        updateOverlaySafeZones()
        insets
    }
}

internal fun buildFrostedPillBackground(density: Float, active: Boolean): Drawable {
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

internal class CloseIconDrawable(private val density: Float) : Drawable() {
    private val halfSpanPx = 6.5f * density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f * density
        strokeCap = Paint.Cap.ROUND
        color = Color.WHITE
    }

    override fun getIntrinsicWidth(): Int = (24f * density).roundToInt()

    override fun getIntrinsicHeight(): Int = (24f * density).roundToInt()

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

internal class TorchIconDrawable(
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

    override fun getIntrinsicWidth(): Int = (24f * density).roundToInt()

    override fun getIntrinsicHeight(): Int = (24f * density).roundToInt()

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
