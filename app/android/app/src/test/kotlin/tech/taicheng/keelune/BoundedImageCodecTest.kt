package tech.taicheng.keelune

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.FileNotFoundException
import java.nio.ByteBuffer
import java.util.zip.CRC32
import java.util.zip.Inflater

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

    @Test
    fun encodeGrayscalePngFromLumaProducesTrueGrayscalePngWithRotationAndDownscaling() {
        // 3x2 luma plane with rowStride = 8, pixelStride = 2:
        // Row 0: [16, 64, 128]
        // Row 1: [32, 96, 240]
        val strided = byteArrayOf(
            16, 0, 64, 0, 128.toByte(), 0, 0, 0,
            32, 0, 96, 0, 240.toByte(), 0,
        )
        // Rotated 90 deg CW -> 2x3:
        // Row 0: [32, 16]
        // Row 1: [96, 64]
        // Row 2: [240, 128]
        val png = encodeGrayscalePngFromLuma(
            luma = strided,
            width = 3,
            height = 2,
            rowStride = 8,
            pixelStride = 2,
            rotationDegrees = 90,
            maxEdgePx = 256,
            maxBytes = 4096L,
        )
        assertTrue(png.size in 32..4096)

        val decoded = decodeGrayscalePngForTest(png)
        assertEquals(2, decoded.width)
        assertEquals(3, decoded.height)
        assertArrayEquals(
            byteArrayOf(
                32, 16,
                96, 64,
                240.toByte(), 128.toByte(),
            ),
            decoded.pixels,
        )

        // Downscaling 600x300 -> 300x150 when maxEdgePx = 300
        val largeLuma = ByteArray(600 * 300) { idx -> ((idx % 600) * 255 / 599).toByte() }
        val downscaledPng = encodeGrayscalePngFromLuma(
            luma = largeLuma,
            width = 600,
            height = 300,
            rowStride = 600,
            pixelStride = 1,
            rotationDegrees = 0,
            maxEdgePx = 300,
            maxBytes = 65_536L,
        )
        val downscaledImg = decodeGrayscalePngForTest(downscaledPng)
        assertEquals(300, downscaledImg.width)
        assertEquals(150, downscaledImg.height)
    }

    data class DecodedGrayscalePng(
        val width: Int,
        val height: Int,
        val pixels: ByteArray,
    )

    companion object {
        fun decodeGrayscalePngForTest(png: ByteArray): DecodedGrayscalePng {
            val expectedSig = byteArrayOf(
                0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            )
            assertTrue("PNG signature mismatch", png.size >= 33 && png.copyOfRange(0, 8).contentEquals(expectedSig))

            var offset = 8
            var width = -1
            var height = -1
            val idatCompressed = ByteArrayOutputStream()
            var sawIend = false

            while (offset < png.size) {
                assertTrue("Truncated chunk header", offset + 8 <= png.size)
                val length = ByteBuffer.wrap(png, offset, 4).int
                val typeBytes = png.copyOfRange(offset + 4, offset + 8)
                val type = String(typeBytes, Charsets.US_ASCII)
                offset += 8
                assertTrue("Invalid chunk length", length >= 0 && offset + length + 4 <= png.size)
                val data = png.copyOfRange(offset, offset + length)
                val expectedCrc = ByteBuffer.wrap(png, offset + length, 4).int.toLong() and 0xFFFFFFFFL
                val crc = CRC32().apply {
                    update(typeBytes)
                    update(data)
                }.value
                assertEquals("CRC mismatch for chunk $type", expectedCrc, crc)
                offset += length + 4

                when (type) {
                    "IHDR" -> {
                        assertEquals(13, length)
                        val ihdr = ByteBuffer.wrap(data)
                        width = ihdr.int
                        height = ihdr.int
                        assertEquals(8, ihdr.get().toInt() and 0xFF) // bitDepth
                        assertEquals(0, ihdr.get().toInt() and 0xFF) // colorType = grayscale
                        assertEquals(0, ihdr.get().toInt() and 0xFF) // compression
                        assertEquals(0, ihdr.get().toInt() and 0xFF) // filter
                        assertEquals(0, ihdr.get().toInt() and 0xFF) // interlace
                    }
                    "IDAT" -> idatCompressed.write(data)
                    "IEND" -> {
                        assertEquals(0, length)
                        sawIend = true
                        break
                    }
                }
            }

            assertTrue("Missing IHDR or IEND", width > 0 && height > 0 && sawIend)
            assertEquals("Trailing bytes after IEND", png.size, offset)

            val rawScanlines = ByteArray(height * (1 + width))
            val inflater = Inflater()
            try {
                inflater.setInput(idatCompressed.toByteArray())
                var totalRead = 0
                while (totalRead < rawScanlines.size && !inflater.finished()) {
                    val count = inflater.inflate(rawScanlines, totalRead, rawScanlines.size - totalRead)
                    if (count == 0 && inflater.needsInput()) break
                    totalRead += count
                }
                assertEquals(rawScanlines.size, totalRead)
                assertTrue(inflater.finished())
            } finally {
                inflater.end()
            }

            val pixels = ByteArray(width * height)
            for (row in 0 until height) {
                val filterType = rawScanlines[row * (1 + width)].toInt() and 0xFF
                assertEquals("Expected filter type 0", 0, filterType)
                System.arraycopy(rawScanlines, row * (1 + width) + 1, pixels, row * width, width)
            }
            return DecodedGrayscalePng(width = width, height = height, pixels = pixels)
        }
    }
}
