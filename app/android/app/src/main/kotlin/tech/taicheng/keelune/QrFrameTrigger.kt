package tech.taicheng.keelune

import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.LuminanceSource
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.qrcode.QRCodeMultiReader
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

private const val MAX_ANALYSIS_PIXELS = 16_777_216L
internal const val DEFAULT_ANALYSIS_INTERVAL_MS = 150L

internal class FrameCaptureGate(
    private val minAnalysisIntervalMs: Long = DEFAULT_ANALYSIS_INTERVAL_MS,
) {
    private val captured = AtomicBoolean(false)
    private val lastAnalyzedAtMs = AtomicLong(Long.MIN_VALUE)

    val isCaptured: Boolean
        get() = captured.get()

    fun tryAcquireManualCapture(): Boolean = captured.compareAndSet(false, true)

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
    ): ByteArray? {
        if (captured.get()) {
            return null
        }
        val previous = lastAnalyzedAtMs.get()
        if (previous != Long.MIN_VALUE && nowElapsedMs - previous < minAnalysisIntervalMs) {
            return null
        }
        if (!lastAnalyzedAtMs.compareAndSet(previous, nowElapsedMs)) {
            return null
        }
        if (!hasQrCodeInLuma(luma, width, height, rowStride, pixelStride)) {
            return null
        }
        if (!captured.compareAndSet(false, true)) {
            return null
        }
        return encodeGrayscalePngFromLuma(
            luma = luma,
            width = width,
            height = height,
            rowStride = rowStride,
            pixelStride = pixelStride,
            rotationDegrees = rotationDegrees,
            maxEdgePx = maxEdgePx,
            maxBytes = maxBytes,
        )
    }
}

private val QR_PRESENCE_HINTS: Map<DecodeHintType, Any> = mapOf(
    DecodeHintType.TRY_HARDER to true,
)

private fun containsQrInSource(source: LuminanceSource): Boolean {
    val binaryBitmap = BinaryBitmap(HybridBinarizer(source))
    val singleReader = QRCodeReader()
    try {
        singleReader.decode(binaryBitmap, QR_PRESENCE_HINTS)
        return true
    } catch (_: ReaderException) {
        // Fall through to multi-code finder partition when multiple codes share a frame.
    } finally {
        singleReader.reset()
    }

    return try {
        val multiResults = QRCodeMultiReader().decodeMultiple(binaryBitmap, QR_PRESENCE_HINTS)
        multiResults.isNotEmpty()
    } catch (_: ReaderException) {
        false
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

internal fun hasQrCodeInLuma(
    luma: ByteArray,
    width: Int,
    height: Int,
    rowStride: Int = width,
    pixelStride: Int = 1,
): Boolean {
    if (width <= 0 || height <= 0 || rowStride < width || pixelStride <= 0) {
        return false
    }
    val pixelCount = width.toLong() * height.toLong()
    if (pixelCount <= 0L || pixelCount > MAX_ANALYSIS_PIXELS) {
        return false
    }
    val minBufferBytes =
        (height.toLong() - 1L) * rowStride.toLong() +
            (width.toLong() - 1L) * pixelStride.toLong() +
            1L
    if (luma.size.toLong() < minBufferBytes) {
        return false
    }

    val planar = ByteArray(pixelCount.toInt())
    try {
        if (pixelStride == 1 && rowStride == width) {
            System.arraycopy(luma, 0, planar, 0, planar.size)
        } else if (pixelStride == 1) {
            for (row in 0 until height) {
                System.arraycopy(luma, row * rowStride, planar, row * width, width)
            }
        } else {
            for (row in 0 until height) {
                val srcRowOffset = row * rowStride
                val dstRowOffset = row * width
                for (col in 0 until width) {
                    planar[dstRowOffset + col] = luma[srcRowOffset + col * pixelStride]
                }
            }
        }

        val source = PlanarYUVLuminanceSource(
            planar,
            width,
            height,
            0,
            0,
            width,
            height,
            false,
        )
        return containsQrInSource(source) || containsQrInSource(source.invert())
    } finally {
        planar.fill(0)
    }
}
