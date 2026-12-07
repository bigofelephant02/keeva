package tech.taicheng.keelune

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.FileNotFoundException

class BoundedImageCodecTest {
    @Test
    fun validateImageBoundsAcceptsExactMaxAndRejectsInvalidOrOversized() {
        validateImageBounds(4096, 2048, 4096)
        validateImageBounds(1, 1, 2560)

        val tooWide = assertThrows(ImageReadException::class.java) {
            validateImageBounds(4097, 100, 4096)
        }
        assertEquals("tooLarge", tooWide.code)

        val tooTall = assertThrows(ImageReadException::class.java) {
            validateImageBounds(100, 2561, 2560)
        }
        assertEquals("tooLarge", tooTall.code)

        val zeroDim = assertThrows(ImageReadException::class.java) {
            validateImageBounds(0, 100, 4096)
        }
        assertEquals("failed", zeroDim.code)
    }

    @Test
    fun validateEncodedBudgetZeroizesOversizedBuffer() {
        val ok = byteArrayOf(1, 2, 3, 4)
        assertArrayEquals(ok, validateEncodedBudget(ok, 4L))

        val oversized = byteArrayOf(9, 8, 7, 6, 5)
        val err = assertThrows(ImageReadException::class.java) {
            validateEncodedBudget(oversized, 4L)
        }
        assertEquals("tooLarge", err.code)
        assertArrayEquals(ByteArray(5), oversized)
    }

    @Test
    fun lumaPlaneToGrayscaleArgbHandlesStrideAndRotationDimensions() {
        // 2x2 image with rowStride = 4 (2 padding bytes per row)
        val luma = byteArrayOf(
            0x10, 0x20, 0x7F, 0x7F,
            0x30, 0x40, 0x7F, 0x7F,
        )
        val argb = lumaPlaneToGrayscaleArgb(
            luma = luma,
            width = 2,
            height = 2,
            rowStride = 4,
            pixelStride = 1,
        )
        assertArrayEquals(
            intArrayOf(
                0xFF101010.toInt(),
                0xFF202020.toInt(),
                0xFF303030.toInt(),
                0xFF404040.toInt(),
            ),
            argb,
        )
        assertEquals(1080 to 1920, effectiveRotatedSize(1920, 1080, 90))
        assertEquals(1920 to 1080, effectiveRotatedSize(1920, 1080, 180))
    }

    @Test
    fun mapImageReadErrorMapsSecurityAndNotFoundCleanly() {
        assertEquals("permissionDenied", mapImageReadError(SecurityException("denied")).code)
        assertEquals("empty", mapImageReadError(FileNotFoundException("missing"), emptyOnNotFound = true).code)
        assertEquals("failed", mapImageReadError(FileNotFoundException("missing"), emptyOnNotFound = false).code)
    }

    @Test
    fun computeBoundedDimensionsPreservesSmallImagesAndScalesLargeProportionally() {
        assertEquals(800 to 600, computeBoundedDimensions(800, 600, 2560))
        assertEquals(2560 to 1440, computeBoundedDimensions(3840, 2160, 2560))
        assertEquals(1440 to 2560, computeBoundedDimensions(2160, 3840, 2560))
        assertEquals(1 to 2560, computeBoundedDimensions(1, 5000, 2560))

        val invalid = assertThrows(ImageReadException::class.java) {
            computeBoundedDimensions(0, 100, 2560)
        }
        assertEquals("failed", invalid.code)
    }

    @Test
    fun computeInSampleSizeSelectsLargestPowerOfTwoWithinBudget() {
        assertEquals(1, computeInSampleSize(1920, 1080, 2560))
        assertEquals(1, computeInSampleSize(4000, 3000, 2560))
        assertEquals(2, computeInSampleSize(6000, 4000, 2560))
        assertEquals(4, computeInSampleSize(12000, 9000, 2560))
        assertEquals(1, computeInSampleSize(0, 100, 2560))
    }

    @Test
    fun cameraCaptureResultStoreTakeAndDiscardZeroizeBuffers() {
        CameraCaptureResultStore.clearAll()

        val first = byteArrayOf(1, 2, 3)
        val replacement = byteArrayOf(4, 5, 6)
        CameraCaptureResultStore.put("tok-1", first)
        CameraCaptureResultStore.put("tok-1", replacement)
        assertArrayEquals(ByteArray(3), first)

        val taken = CameraCaptureResultStore.take("tok-1")
        assertArrayEquals(byteArrayOf(4, 5, 6), taken)
        assertEquals(null, CameraCaptureResultStore.take("tok-1"))

        val discarded = byteArrayOf(7, 8, 9)
        CameraCaptureResultStore.put("tok-2", discarded)
        CameraCaptureResultStore.discard("tok-2")
        assertArrayEquals(ByteArray(3), discarded)
        assertEquals(null, CameraCaptureResultStore.take("tok-2"))

        val cleared = byteArrayOf(10, 11)
        CameraCaptureResultStore.put("tok-3", cleared)
        CameraCaptureResultStore.clearAll()
        assertArrayEquals(ByteArray(2), cleared)
    }
}
