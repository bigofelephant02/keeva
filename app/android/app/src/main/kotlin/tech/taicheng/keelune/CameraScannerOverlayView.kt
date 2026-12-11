package tech.taicheng.keelune

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.view.View
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.DecelerateInterpolator
import kotlin.math.roundToInt

internal class CameraScannerOverlayView(context: Context) : View(context) {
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

    private fun scanLineY(): Float {
        val minY = cutoutRect.top + scanVerticalMarginPx
        val maxY = cutoutRect.bottom - scanVerticalMarginPx
        return minY + (maxY - minY) * scanFraction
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
        updateCutoutPaths(r, arm)
        updateScanLineShaders(cutoutRect.left, cutoutRect.right)
        onCutoutBoundsChanged?.invoke(bounds)
    }

    private fun updateCutoutPaths(r: Float, arm: Float) {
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
        bracketPath.moveTo(l, t + arm)
        bracketPath.lineTo(l, t + r)
        bracketPath.arcTo(l, t, l + d, t + d, 180f, 90f, false)
        bracketPath.lineTo(l + arm, t)

        bracketPath.moveTo(ri - arm, t)
        bracketPath.lineTo(ri - r, t)
        bracketPath.arcTo(ri - d, t, ri, t + d, 270f, 90f, false)
        bracketPath.lineTo(ri, t + arm)

        bracketPath.moveTo(ri, b - arm)
        bracketPath.lineTo(ri, b - r)
        bracketPath.arcTo(ri - d, b - d, ri, b, 0f, 90f, false)
        bracketPath.lineTo(ri - arm, b)

        bracketPath.moveTo(l + arm, b)
        bracketPath.lineTo(l + r, b)
        bracketPath.arcTo(l, b - d, l + d, b, 90f, 90f, false)
        bracketPath.lineTo(l, b - arm)
    }

    private fun updateScanLineShaders(left: Float, right: Float) {
        val gradLeft = left + scanHorizontalInsetPx
        val gradRight = right - scanHorizontalInsetPx
        if (gradRight <= gradLeft || (gradLeft == lastGradientLeft && gradRight == lastGradientRight)) {
            return
        }
        lastGradientLeft = gradLeft
        lastGradientRight = gradRight
        scanLinePaint.shader = LinearGradient(
            gradLeft, 0f, gradRight, 0f,
            intArrayOf(0x00FFFFFF, 0x8CFFFFFF.toInt(), 0x00FFFFFF),
            floatArrayOf(0f, 0.5f, 1f),
            Shader.TileMode.CLAMP,
        )
        scanGlowPaint.shader = LinearGradient(
            gradLeft, 0f, gradRight, 0f,
            intArrayOf(0x00FFFFFF, 0x1EFFFFFF, 0x00FFFFFF),
            floatArrayOf(0f, 0.5f, 1f),
            Shader.TileMode.CLAMP,
        )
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
                val y = scanLineY()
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
