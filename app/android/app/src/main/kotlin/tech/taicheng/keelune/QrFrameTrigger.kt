package tech.taicheng.keelune

import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

internal const val DEFAULT_ANALYSIS_INTERVAL_MS = 150L
private const val MAX_CAMERA_FRAME_BYTES = 32L * 1024L * 1024L

internal class LumaFrameScratch {
    private var yBuffer = ByteArray(0)
    private var packedBuffer = ByteArray(0)
    internal val pngScratch = LumaPngEncodeScratch()

    internal fun borrowYBuffer(requiredBytes: Int): ByteArray {
        if (yBuffer.size != requiredBytes) {
            yBuffer.fill(0)
            yBuffer = ByteArray(requiredBytes)
        }
        return yBuffer
    }

    internal fun borrowPackedBuffer(pixelCount: Int): ByteArray {
        if (packedBuffer.size != pixelCount) {
            packedBuffer.fill(0)
            packedBuffer = ByteArray(pixelCount)
        }
        return packedBuffer
    }

    fun clear() {
        yBuffer.fill(0)
        packedBuffer.fill(0)
        pngScratch.clear()
    }
}

internal class FrameCaptureGate(
    private val minAnalysisIntervalMs: Long = DEFAULT_ANALYSIS_INTERVAL_MS,
    private val qrProbe: (ByteArray, Int, Int, Int) -> Boolean = SystemAutofillNative::probeLumaQrPresence,
) {
    private val captured = AtomicBoolean(false)
    private val lastAnalyzedAtMs = AtomicLong(Long.MIN_VALUE)
    private val defaultPngScratch = LumaPngEncodeScratch()

    val isCaptured: Boolean
        get() = captured.get()

    /**
     * Claims the next analysis slot. Callers check this BEFORE copying a frame so
     * throttled frames cost nothing. Returns false when captured or inside the interval.
     */
    fun acquireAnalysisSlot(nowElapsedMs: Long): Boolean {
        if (captured.get()) {
            return false
        }
        val previous = lastAnalyzedAtMs.get()
        if (previous != Long.MIN_VALUE && nowElapsedMs - previous < minAnalysisIntervalMs) {
            return false
        }
        if (!lastAnalyzedAtMs.compareAndSet(previous, nowElapsedMs)) {
            return false
        }
        return true
    }

    fun tryAutoCaptureFromLuma(
        luma: ByteArray,
        width: Int,
        height: Int,
        rowStride: Int = width,
        pixelStride: Int = 1,
        rotationDegrees: Int = 0,
        maxEdgePx: Int,
        maxBytes: Long,
        nowElapsedMs: Long,
        scratch: LumaFrameScratch? = null,
    ): ByteArray? {
        if (!acquireAnalysisSlot(nowElapsedMs)) {
            return null
        }
        return captureFromAcquiredSlot(
            luma = luma,
            width = width,
            height = height,
            rowStride = rowStride,
            pixelStride = pixelStride,
            rotationDegrees = rotationDegrees,
            maxEdgePx = maxEdgePx,
            maxBytes = maxBytes,
            scratch = scratch,
        )
    }

    /** Analyzes a frame whose slot was already claimed through [acquireAnalysisSlot]. */
    fun captureFromAcquiredSlot(
        luma: ByteArray,
        width: Int,
        height: Int,
        rowStride: Int = width,
        pixelStride: Int = 1,
        rotationDegrees: Int = 0,
        maxEdgePx: Int,
        maxBytes: Long,
        scratch: LumaFrameScratch? = null,
    ): ByteArray? {
        if (!hasQrCodeInLuma(luma, width, height, rowStride, pixelStride, scratch, qrProbe)) {
            return null
        }
        if (!captured.compareAndSet(false, true)) {
            return null
        }
        return try {
            encodeGrayscalePngFromLuma(
                luma = luma,
                width = width,
                height = height,
                rowStride = rowStride,
                pixelStride = pixelStride,
                rotationDegrees = rotationDegrees,
                maxEdgePx = maxEdgePx,
                maxBytes = maxBytes,
                scratch = scratch?.pngScratch ?: defaultPngScratch,
            )
        } catch (error: ImageReadException) {
            captured.set(false)
            if (error.code == "tooLarge") {
                return null
            }
            throw error
        } catch (t: Throwable) {
            captured.set(false)
            throw t
        }
    }
}

internal fun copyBoundedYPlane(
    width: Int,
    height: Int,
    rowStride: Int,
    pixelStride: Int,
    remaining: Int,
    scratch: LumaFrameScratch? = null,
    readInto: (ByteArray) -> Unit,
): ByteArray? {
    if (width <= 0 || height <= 0 || rowStride < width || pixelStride <= 0 || remaining <= 0) {
        return null
    }
    val required = (height.toLong() - 1L) * rowStride.toLong() +
        (width.toLong() - 1L) * pixelStride.toLong() +
        1L
    if (required <= 0L || required > MAX_CAMERA_FRAME_BYTES || remaining.toLong() < required) {
        return null
    }
    val luma = scratch?.borrowYBuffer(required.toInt()) ?: ByteArray(required.toInt())
    return try {
        readInto(luma)
        luma
    } catch (t: Throwable) {
        luma.fill(0)
        throw t
    }
}

internal fun hasQrCodeInLuma(
    luma: ByteArray,
    width: Int,
    height: Int,
    rowStride: Int = width,
    pixelStride: Int = 1,
    scratch: LumaFrameScratch? = null,
    qrProbe: (ByteArray, Int, Int, Int) -> Boolean = SystemAutofillNative::probeLumaQrPresence,
): Boolean {
    if (width <= 0 || height <= 0 || rowStride < width || pixelStride <= 0) {
        return false
    }
    val minBufferBytes =
        (height.toLong() - 1L) * rowStride.toLong() +
            (width.toLong() - 1L) * pixelStride.toLong() +
            1L
    if (minBufferBytes <= 0L || luma.size.toLong() < minBufferBytes) {
        return false
    }

    if (pixelStride == 1) {
        return qrProbe(luma, width, height, rowStride)
    }
    val pixelCountLong = width.toLong() * height.toLong()
    if (pixelCountLong <= 0L || pixelCountLong > MAX_CAMERA_FRAME_BYTES) {
        return false
    }
    val packed = scratch?.borrowPackedBuffer(pixelCountLong.toInt()) ?: ByteArray(pixelCountLong.toInt())
    try {
        for (row in 0 until height) {
            val srcRowOffset = row * rowStride
            val dstRowOffset = row * width
            for (col in 0 until width) {
                packed[dstRowOffset + col] = luma[srcRowOffset + col * pixelStride]
            }
        }
        return qrProbe(packed, width, height, width)
    } finally {
        packed.fill(0)
    }
}

internal data class CutoutBounds(
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
) {
    val size: Float
        get() = right - left
}

internal fun computeViewfinderCutoutBounds(
    viewWidthPx: Int,
    viewHeightPx: Int,
    density: Float,
    topReservedPx: Int,
    bottomReservedPx: Int,
): CutoutBounds {
    if (viewWidthPx <= 0 || viewHeightPx <= 0 || density <= 0f) {
        return CutoutBounds(0f, 0f, 0f, 0f)
    }
    val minSidePx = 220f * density
    val maxSidePx = 300f * density
    val compactFloorPx = 120f * density
    val horizontalMarginPx = 24f * density
    val verticalMarginPx = 12f * density

    val shorterEdge = minOf(viewWidthPx, viewHeightPx).toFloat()
    val preferredSide = (shorterEdge * 0.68f).coerceIn(minSidePx, maxSidePx)
    val maxWidth = (viewWidthPx - horizontalMarginPx * 2f).coerceAtLeast(1f)
    val bandTop = topReservedPx.toFloat() + verticalMarginPx
    val bandBottom = (viewHeightPx.toFloat() - bottomReservedPx.toFloat() - verticalMarginPx)
        .coerceAtLeast(bandTop + 1f)
    val maxHeight = bandBottom - bandTop

    val side = minOf(preferredSide, maxWidth, maxHeight)
        .coerceAtLeast(minOf(compactFloorPx, maxWidth, maxHeight))
    val cx = viewWidthPx / 2f
    val cy = ((bandTop + bandBottom) / 2f).coerceIn(
        topReservedPx.toFloat() + side / 2f,
        (viewHeightPx.toFloat() - bottomReservedPx.toFloat() - side / 2f)
            .coerceAtLeast(topReservedPx.toFloat() + side / 2f),
    )
    val half = side / 2f
    return CutoutBounds(
        left = cx - half,
        top = cy - half,
        right = cx + half,
        bottom = cy + half,
    )
}
