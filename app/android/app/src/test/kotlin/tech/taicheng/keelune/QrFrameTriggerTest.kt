package tech.taicheng.keelune

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QrFrameTriggerTest {
    @Test
    fun hasQrCodeInLumaForwardsTightOrPaddedFramesToInjectableProbeAndZeroizesPackedCopy() {
        val observedCalls = mutableListOf<Triple<Int, Int, Int>>()
        val capturedPacked = mutableListOf<ByteArray>()
        val probe: (ByteArray, Int, Int, Int) -> Boolean = { luma, w, h, rowStride ->
            observedCalls += Triple(w, h, rowStride)
            capturedPacked += luma
            luma.any { it == 0x11.toByte() }
        }

        // pixelStride == 1 passes original buffer with rowStride directly (no copy).
        val padded = ByteArray(10 * 16) { 0xEE.toByte() }
        padded[3 * 16 + 4] = 0x11
        assertTrue(
            hasQrCodeInLuma(
                luma = padded,
                width = 12,
                height = 10,
                rowStride = 16,
                pixelStride = 1,
                qrProbe = probe,
            ),
        )
        assertEquals(listOf(Triple(12, 10, 16)), observedCalls)
        assertTrue(capturedPacked.single() === padded)

        // pixelStride == 2 packs tightly to rowStride = width and zeroizes packed copy afterwards.
        observedCalls.clear()
        capturedPacked.clear()
        val strided = ByteArray(4 * 12) { 0xEE.toByte() }
        strided[2 * 12 + 3 * 2] = 0x11
        assertTrue(
            hasQrCodeInLuma(
                luma = strided,
                width = 5,
                height = 4,
                rowStride = 12,
                pixelStride = 2,
                qrProbe = probe,
            ),
        )
        assertEquals(listOf(Triple(5, 4, 5)), observedCalls)
        val packedBuf = capturedPacked.single()
        assertFalse(packedBuf === strided)
        assertArrayEquals(ByteArray(20), packedBuf)
    }

    @Test
    fun hasQrCodeInLumaRejectsInvalidDimensionsAndShortBuffersBeforeProbe() {
        var probeCalls = 0
        val probe: (ByteArray, Int, Int, Int) -> Boolean = { _, _, _, _ ->
            probeCalls += 1
            true
        }
        assertFalse(hasQrCodeInLuma(ByteArray(16), width = 0, height = 4, qrProbe = probe))
        assertFalse(hasQrCodeInLuma(ByteArray(16), width = 4, height = 0, qrProbe = probe))
        assertFalse(hasQrCodeInLuma(ByteArray(16), width = 4, height = 4, rowStride = 3, qrProbe = probe))
        assertFalse(hasQrCodeInLuma(ByteArray(16), width = 4, height = 4, pixelStride = 0, qrProbe = probe))
        assertFalse(hasQrCodeInLuma(ByteArray(15), width = 4, height = 4, rowStride = 4, qrProbe = probe))
        assertEquals(0, probeCalls)
    }

    @Test
    fun frameCaptureGateTriggersFullFrameBoundedGrayscalePngOnProbeMatch() {
        val frameWidth = 640
        val frameHeight = 320
        val luma = ByteArray(frameWidth * frameHeight) { idx ->
            if ((idx / 8) % 2 == 0) 0x10.toByte() else 0xF0.toByte()
        }

        val gate = FrameCaptureGate(
            minAnalysisIntervalMs = 150L,
            qrProbe = { _, w, h, _ -> w == frameWidth && h == frameHeight },
        )
        val pngBytes = gate.tryAutoCaptureFromLuma(
            luma = luma,
            width = frameWidth,
            height = frameHeight,
            rowStride = frameWidth,
            pixelStride = 1,
            rotationDegrees = 90,
            maxEdgePx = 480,
            maxBytes = 512_000L,
            nowElapsedMs = 1_000L,
        )
        assertNotNull(pngBytes)
        assertTrue(gate.isCaptured)

        // Rotated 90 deg CW (320x640) and floor-scaled to maxEdgePx=480 -> 240x480 full frame.
        val decodedPng = BoundedImageCodecTest.decodeGrayscalePngForTest(pngBytes!!)
        assertEquals(240, decodedPng.width)
        assertEquals(480, decodedPng.height)
    }

    @Test
    fun frameCaptureGateEnforcesThrottleAndSingleWinnerExclusivity() {
        val width = 120
        val height = 80
        val luma = ByteArray(width * height) { 0xE0.toByte() }
        var probeAllowed = false

        val gate = FrameCaptureGate(
            minAnalysisIntervalMs = 150L,
            qrProbe = { _, _, _, _ -> probeAllowed },
        )
        assertNull(
            gate.tryAutoCaptureFromLuma(
                luma = luma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 128_000L,
                nowElapsedMs = 1_000L,
            ),
        )
        probeAllowed = true
        // Within 150ms throttle window after previous analyzed frame -> skipped
        assertNull(
            gate.tryAutoCaptureFromLuma(
                luma = luma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 128_000L,
                nowElapsedMs = 1_080L,
            ),
        )
        assertFalse(gate.isCaptured)

        // At 1160ms (>= 150ms since 1000ms) -> triggers and wins gate
        val capturedPng = gate.tryAutoCaptureFromLuma(
            luma = luma,
            width = width,
            height = height,
            maxEdgePx = 300,
            maxBytes = 128_000L,
            nowElapsedMs = 1_160L,
        )
        assertNotNull(capturedPng)
        assertTrue(gate.isCaptured)
        assertNull(
            gate.tryAutoCaptureFromLuma(
                luma = luma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 128_000L,
                nowElapsedMs = 1_500L,
            ),
        )
    }

    @Test
    fun acquireAnalysisSlotThrottlesBeforeAnyPixelWork() {
        val gate = FrameCaptureGate(minAnalysisIntervalMs = 150L, qrProbe = { _, _, _, _ -> false })
        assertTrue(gate.acquireAnalysisSlot(1_000L))
        assertFalse(gate.acquireAnalysisSlot(1_100L))
        assertTrue(gate.acquireAnalysisSlot(1_150L))
    }

    @Test
    fun copyBoundedYPlaneBoundsAllocationAndRejectsOversizeOrShortBuffers() {
        // 4x3 with rowStride=6, pixelStride=1 -> required = (3-1)*6 + (4-1)*1 + 1 = 16 bytes even if remaining is 64.
        val source = ByteArray(64) { idx -> idx.toByte() }
        val copied = copyBoundedYPlane(
            width = 4,
            height = 3,
            rowStride = 6,
            pixelStride = 1,
            remaining = source.size,
        ) { dst ->
            System.arraycopy(source, 0, dst, 0, dst.size)
        }
        assertNotNull(copied)
        assertEquals(16, copied!!.size)
        assertArrayEquals(source.copyOf(16), copied)

        // Short remaining buffer -> null without copy.
        assertNull(
            copyBoundedYPlane(
                width = 4,
                height = 3,
                rowStride = 6,
                pixelStride = 1,
                remaining = 15,
            ) { error("must not copy short buffer") },
        )

        // Oversized dimensions exceeding bounded frame copy cap -> null without allocating.
        assertNull(
            copyBoundedYPlane(
                width = 8192,
                height = 8192,
                rowStride = 8192,
                pixelStride = 1,
                remaining = 67_108_864,
            ) { error("must not copy oversized frame") },
        )
    }

    @Test
    fun computeViewfinderCutoutBoundsClampsTo220Through300DpAndAvoidsControlOverlap() {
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

        val tablet = computeViewfinderCutoutBounds(
            viewWidthPx = 1800,
            viewHeightPx = 2400,
            density = 2f,
            topReservedPx = 160,
            bottomReservedPx = 360,
        )
        assertEquals(600f, tablet.size, 0.5f)

        val compact = computeViewfinderCutoutBounds(
            viewWidthPx = 600,
            viewHeightPx = 1400,
            density = 2f,
            topReservedPx = 140,
            bottomReservedPx = 320,
        )
        assertEquals(440f, compact.size, 0.5f)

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

    @Test
    fun lumaFrameScratchReusesYAndPackedBuffersAcrossSameSizedFramesAndWipesOnClear() {
        val scratch = LumaFrameScratch()
        val source1 = ByteArray(48) { idx -> (idx + 1).toByte() }
        val source2 = ByteArray(48) { idx -> (idx + 50).toByte() }
        val buf1 = copyBoundedYPlane(
            width = 5,
            height = 4,
            rowStride = 12,
            pixelStride = 2,
            remaining = source1.size,
            scratch = scratch,
        ) { dst -> System.arraycopy(source1, 0, dst, 0, dst.size) }
        val buf2 = copyBoundedYPlane(
            width = 5,
            height = 4,
            rowStride = 12,
            pixelStride = 2,
            remaining = source2.size,
            scratch = scratch,
        ) { dst -> System.arraycopy(source2, 0, dst, 0, dst.size) }
        assertNotNull(buf1)
        assertTrue("Expected identical Y buffer instance to be reused", buf1 === buf2)

        val observedPacked = mutableListOf<ByteArray>()
        val probe: (ByteArray, Int, Int, Int) -> Boolean = { luma, _, _, _ ->
            observedPacked += luma
            false
        }
        hasQrCodeInLuma(buf2!!, width = 5, height = 4, rowStride = 12, pixelStride = 2, scratch = scratch, qrProbe = probe)
        hasQrCodeInLuma(buf2, width = 5, height = 4, rowStride = 12, pixelStride = 2, scratch = scratch, qrProbe = probe)
        assertEquals(2, observedPacked.size)
        assertTrue("Expected identical packed buffer instance to be reused", observedPacked[0] === observedPacked[1])
        assertArrayEquals(ByteArray(20), observedPacked[1])

        scratch.clear()
        assertArrayEquals(ByteArray(buf2.size), buf2)
    }

    @Test
    fun repeatedTooLargeFramesBeyondFiveResetGateWithoutAbortingAndNonTooLargeRethrowsAfterReset() {
        val width = 120
        val height = 80
        val luma = ByteArray(width * height) { idx -> ((idx * 37) xor (idx ushr 2)).toByte() }
        val gate = FrameCaptureGate(
            minAnalysisIntervalMs = 150L,
            qrProbe = { _, _, _, _ -> true },
        )

        // Even 8 consecutive tooLarge frames (> 5) must NOT abort; gate resets to uncaptured each time.
        var timestamp = 1_000L
        repeat(8) {
            val attempt = gate.tryAutoCaptureFromLuma(
                luma = luma,
                width = width,
                height = height,
                maxEdgePx = 300,
                maxBytes = 80L,
                nowElapsedMs = timestamp,
            )
            assertNull(attempt)
            assertFalse(gate.isCaptured)
            timestamp += 200L
        }

        // Non-tooLarge ImageReadException (e.g. invalid maxEdgePx = 0 -> failed) resets gate and rethrows.
        val failedErr = org.junit.Assert.assertThrows(ImageReadException::class.java) {
            gate.tryAutoCaptureFromLuma(
                luma = luma,
                width = width,
                height = height,
                maxEdgePx = 0,
                maxBytes = 128_000L,
                nowElapsedMs = timestamp,
            )
        }
        assertEquals("failed", failedErr.code)
        assertFalse(gate.isCaptured)
        timestamp += 200L

        // Subsequent valid frame captures cleanly.
        val recovered = gate.tryAutoCaptureFromLuma(
            luma = luma,
            width = width,
            height = height,
            maxEdgePx = 300,
            maxBytes = 128_000L,
            nowElapsedMs = timestamp,
        )
        assertNotNull(recovered)
        assertTrue(gate.isCaptured)
    }
}
