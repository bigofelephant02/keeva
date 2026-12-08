package tech.taicheng.keelune

import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.EncodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.qrcode.QRCodeMultiReader
import com.google.zxing.qrcode.QRCodeWriter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random

class QrFrameTriggerTest {
    @Test
    fun hasQrCodeInLumaDetectsQrAndRejectsBlankOrNoiseFrames() {
        val frameWidth = 360
        val frameHeight = 280
        val rowStride = 384 // Padded stride with unpadded final row, matching Camera2 Y-plane buffers.
        val bufferSize = (frameHeight - 1) * rowStride + frameWidth
        val qrLuma = ByteArray(bufferSize) { 0xEE.toByte() }
        stampQrOntoLuma(
            luma = qrLuma,
            rowStride = rowStride,
            left = 80,
            top = 40,
            sizePx = 180,
            payload = "https://synthetic.invalid/sample-alpha",
        )

        assertTrue(
            hasQrCodeInLuma(
                luma = qrLuma,
                width = frameWidth,
                height = frameHeight,
                rowStride = rowStride,
                pixelStride = 1,
            ),
        )

        val blankLuma = ByteArray(frameWidth * frameHeight) { 0xD0.toByte() }
        assertFalse(hasQrCodeInLuma(blankLuma, frameWidth, frameHeight))

        val invertedLuma = ByteArray(frameWidth * frameHeight) { 0x14.toByte() }
        stampQrOntoLuma(
            luma = invertedLuma,
            rowStride = frameWidth,
            left = 80,
            top = 40,
            sizePx = 180,
            payload = "https://synthetic.invalid/inverted-dark-surface",
            darkLuma = 0xF2,
            lightLuma = 0x14,
        )
        assertTrue(hasQrCodeInLuma(invertedLuma, frameWidth, frameHeight))

        val rng = Random(424242L)
        val noiseLuma = ByteArray(frameWidth * frameHeight)
        rng.nextBytes(noiseLuma)
        assertFalse(hasQrCodeInLuma(noiseLuma, frameWidth, frameHeight))
    }

    @Test
    fun multiQrFrameTriggersFullFrameBoundedGrayscalePngPreservingAllCodes() {
        val frameWidth = 720
        val frameHeight = 400
        val multiQrLuma = ByteArray(frameWidth * frameHeight) { 0xEE.toByte() }
        val firstPayload = "https://synthetic.invalid/code-one"
        val secondPayload = "https://synthetic.invalid/code-two"

        stampQrOntoLuma(
            luma = multiQrLuma,
            rowStride = frameWidth,
            left = 40,
            top = 80,
            sizePx = 240,
            payload = firstPayload,
        )
        stampQrOntoLuma(
            luma = multiQrLuma,
            rowStride = frameWidth,
            left = 440,
            top = 80,
            sizePx = 240,
            payload = secondPayload,
        )

        val gate = FrameCaptureGate(minAnalysisIntervalMs = 150L)
        val pngBytes = gate.tryAutoCaptureFromLuma(
            luma = multiQrLuma,
            width = frameWidth,
            height = frameHeight,
            rowStride = frameWidth,
            pixelStride = 1,
            rotationDegrees = 90,
            maxEdgePx = 540,
            maxBytes = 512_000L,
            nowElapsedMs = 1_000L,
        )
        assertNotNull(pngBytes)
        assertTrue(gate.isCaptured)

        // Rotated 90 deg CW (400x720) and bounded to maxEdgePx=540 -> 300x540 full frame
        val decodedPng = BoundedImageCodecTest.decodeGrayscalePngForTest(pngBytes!!)
        assertEquals(300, decodedPng.width)
        assertEquals(540, decodedPng.height)

        val source = PlanarYUVLuminanceSource(
            decodedPng.pixels,
            decodedPng.width,
            decodedPng.height,
            0,
            0,
            decodedPng.width,
            decodedPng.height,
            false,
        )
        val results = QRCodeMultiReader().decodeMultiple(
            BinaryBitmap(HybridBinarizer(source)),
            mapOf(DecodeHintType.TRY_HARDER to true),
        )
        val decodedPayloads = results.map { it.text }.toSet()
        assertEquals(setOf(firstPayload, secondPayload), decodedPayloads)
    }

    @Test
    fun frameCaptureGateEnforcesThrottleAndSingleWinnerExclusivity() {
        val width = 300
        val height = 300
        val blankLuma = ByteArray(width * height) { 0xE0.toByte() }
        val qrLuma = ByteArray(width * height) { 0xF0.toByte() }
        stampQrOntoLuma(
            luma = qrLuma,
            rowStride = width,
            left = 50,
            top = 50,
            sizePx = 200,
            payload = "https://synthetic.invalid/single-win",
        )

        val autoWinnerGate = FrameCaptureGate(minAnalysisIntervalMs = 150L)
        assertNull(
            autoWinnerGate.tryAutoCaptureFromLuma(
                luma = blankLuma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 128_000L,
                nowElapsedMs = 1_000L,
            ),
        )
        // Within 150ms throttle window after previous analyzed frame -> skipped
        assertNull(
            autoWinnerGate.tryAutoCaptureFromLuma(
                luma = qrLuma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 128_000L,
                nowElapsedMs = 1_080L,
            ),
        )
        assertFalse(autoWinnerGate.isCaptured)

        // At 1160ms (>= 150ms since 1000ms) -> triggers and wins gate
        val capturedPng = autoWinnerGate.tryAutoCaptureFromLuma(
            luma = qrLuma,
            width = width,
            height = height,
            maxEdgePx = 300,
            maxBytes = 128_000L,
            nowElapsedMs = 1_160L,
        )
        assertNotNull(capturedPng)
        assertTrue(autoWinnerGate.isCaptured)
        assertFalse(autoWinnerGate.tryAcquireManualCapture())
        assertNull(
            autoWinnerGate.tryAutoCaptureFromLuma(
                luma = qrLuma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 128_000L,
                nowElapsedMs = 1_500L,
            ),
        )

        // Manual shutter wins first -> blocks both second manual tap and auto-shutter
        val manualWinnerGate = FrameCaptureGate(minAnalysisIntervalMs = 150L)
        assertTrue(manualWinnerGate.tryAcquireManualCapture())
        assertTrue(manualWinnerGate.isCaptured)
        assertFalse(manualWinnerGate.tryAcquireManualCapture())
        assertNull(
            manualWinnerGate.tryAutoCaptureFromLuma(
                luma = qrLuma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 128_000L,
                nowElapsedMs = 2_000L,
            ),
        )
    }

    @Test
    fun computeViewfinderCutoutBoundsClampsTo220Through300DpAndAvoidsControlOverlap() {
        // Standard 393x852dp phone at 3x density (1179x2556px): 68% of 393dp = 267.24dp -> ~801.7px
        val standard = computeViewfinderCutoutBounds(
            viewWidthPx = 1179,
            viewHeightPx = 2556,
            density = 3f,
            topReservedPx = 312,
            bottomReservedPx = 564,
        )
        assertEquals(801.72f, standard.size, 1f)
        assertEquals(1179f / 2f, (standard.left + standard.right) / 2f, 0.5f)
        assertTrue(standard.top >= 312f)
        assertTrue(standard.bottom <= 2556f - 564f)

        // Wide tablet 900x1200dp at 2x density (1800x2400px): clamped at 300dp (600px)
        val tablet = computeViewfinderCutoutBounds(
            viewWidthPx = 1800,
            viewHeightPx = 2400,
            density = 2f,
            topReservedPx = 160,
            bottomReservedPx = 360,
        )
        assertEquals(600f, tablet.size, 0.5f)

        // Narrow compact screen 300x700dp at 2x density (600x1400px): 68% of 300dp = 204dp -> clamped up to 220dp (440px)
        val compact = computeViewfinderCutoutBounds(
            viewWidthPx = 600,
            viewHeightPx = 1400,
            density = 2f,
            topReservedPx = 140,
            bottomReservedPx = 320,
        )
        assertEquals(440f, compact.size, 0.5f)

        // Tight landscape/split-screen height where available vertical band is smaller than 220dp
        val tightSplit = computeViewfinderCutoutBounds(
            viewWidthPx = 1200,
            viewHeightPx = 700,
            density = 2f,
            topReservedPx = 140,
            bottomReservedPx = 260,
        )
        assertTrue(tightSplit.top >= 140f)
        assertTrue(tightSplit.bottom <= 700f - 260f)
        assertTrue(tightSplit.size > 150f)
    }

    companion object {
        fun stampQrOntoLuma(
            luma: ByteArray,
            rowStride: Int,
            left: Int,
            top: Int,
            sizePx: Int,
            payload: String,
            darkLuma: Int = 0x10,
            lightLuma: Int = 0xF0,
        ) {
            val matrix = QRCodeWriter().encode(
                payload,
                BarcodeFormat.QR_CODE,
                sizePx,
                sizePx,
                mapOf(EncodeHintType.MARGIN to 2),
            )
            for (y in 0 until matrix.height) {
                val dstRow = (top + y) * rowStride
                for (x in 0 until matrix.width) {
                    val value = if (matrix.get(x, y)) darkLuma else lightLuma
                    luma[dstRow + left + x] = value.toByte()
                }
            }
        }
    }
}
