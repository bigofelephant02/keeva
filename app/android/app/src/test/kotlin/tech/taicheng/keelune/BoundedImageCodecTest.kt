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
    fun computeBoundedDimensionsPreservesSmallImagesAndScalesLargeWithFloor() {
        assertEquals(800 to 600, computeBoundedDimensions(800, 600, 2560))
        assertEquals(2560 to 1440, computeBoundedDimensions(3840, 2160, 2560))
        assertEquals(1440 to 2560, computeBoundedDimensions(2160, 3840, 2560))
        assertEquals(1 to 2560, computeBoundedDimensions(1, 5000, 2560))
        // 99 * (50 / 100.0) = 49.5 -> must floor to 49, not round to 50.
        assertEquals(50 to 49, computeBoundedDimensions(100, 99, 50))
        assertEquals(49 to 50, computeBoundedDimensions(99, 100, 50))

        val invalid = assertThrows(ImageReadException::class.java) {
            computeBoundedDimensions(0, 100, 2560)
        }
        assertEquals("failed", invalid.code)

        val invalidEdge = assertThrows(ImageReadException::class.java) {
            computeBoundedDimensions(100, 100, 0)
        }
        assertEquals("failed", invalidEdge.code)
    }

    @Test
    fun boundedImageStreamRejectsInvalidBudgetAndOversizeStreamsBeforeDecode() {
        val neverRead = object : java.io.InputStream() {
            override fun read(): Int = error("must not read stream")
            override fun read(b: ByteArray, off: Int, len: Int): Int = error("must not read stream")
        }
        val badBudget = assertThrows(ImageReadException::class.java) {
            readBoundedImageStream(neverRead, maxBytes = 0L, sizeHint = null)
        }
        assertEquals("failed", badBudget.code)

        val overHint = assertThrows(ImageReadException::class.java) {
            readBoundedImageStream(neverRead, maxBytes = 100L, sizeHint = 101L)
        }
        assertEquals("tooLarge", overHint.code)

        val payload = ByteArray(128) { 0x2A }
        assertArrayEquals(
            payload,
            readBoundedImageStream(java.io.ByteArrayInputStream(payload), maxBytes = 128L, sizeHint = null),
        )
        val overStream = assertThrows(ImageReadException::class.java) {
            readBoundedImageStream(java.io.ByteArrayInputStream(payload), maxBytes = 127L, sizeHint = null)
        }
        assertEquals("tooLarge", overStream.code)
    }

    @Test
    fun mobileImageCaptureReadsPhotoWithAllowDownscaleFalse() {
        var capturedAllowDownscale: Boolean? = null
        val service = AndroidImageCaptureService(
            context = android.content.ContextWrapper(null),
            executor = DirectExecutorService(),
            photoSourceLauncher = { cb ->
                cb(
                    ImageStreamSource { _, _, _, allowDownscale ->
                        capturedAllowDownscale = allowDownscale
                        throw ImageReadException("tooLarge")
                    },
                )
            },
            cameraPermissionLauncher = { cb -> cb(false) },
            cameraCaptureLauncher = { _, cb -> cb(0, null) },
            mainPoster = { r -> r.run() },
        )
        var outcome: Result<ByteArray>? = null
        service.pickPhotoImage(maxEdgePx = 4096, maxBytes = 1024L) { outcome = it }
        assertEquals(false, capturedAllowDownscale)
        assertEquals("tooLarge", (outcome!!.exceptionOrNull() as ImageReadException).code)
    }

    @Test
    fun computeInSampleSizeSelectsLargestPowerOfTwoWithinBudgetAndGuardsJvmOverflow() {
        assertEquals(1, computeInSampleSize(1920, 1080, 2560))
        assertEquals(1, computeInSampleSize(4000, 3000, 2560))
        assertEquals(2, computeInSampleSize(6000, 4000, 2560))
        assertEquals(4, computeInSampleSize(12000, 9000, 2560))
        assertEquals(1, computeInSampleSize(0, 100, 2560))
        // 30000x30000 * 4 = 3.6GB > Int.MAX_VALUE -> steps up inSampleSize to stay within JVM ARGB Int limit.
        assertEquals(2, computeInSampleSize(30_000, 30_000, 40_000))
    }

    @Test
    fun validateImageBoundsRespectsCallerBudgetWithoutHardcoded4096AndGuardsJvmOverflow() {
        // Caller budget 5000/8192 with few pixels must NOT be rejected by a hardcoded 4096 ceiling.
        validateImageBounds(4097, 4, 8192)
        validateImageBounds(5000, 1, 5000)

        // Genuine JVM ARGB_8888 Int overflow (30000x30000 * 4 > Int.MAX_VALUE) still rejects tooLarge safely.
        val jvmOverflow = assertThrows(ImageReadException::class.java) {
            validateImageBounds(30_000, 30_000, 40_000)
        }
        assertEquals("tooLarge", jvmOverflow.code)
    }

    @Test
    fun compliantBoundedPngPassthroughAcceptsCallerEdgeOver4096WhenWithinCallerBudget() {
        val wideLowPixelPng = encodeGrayscalePngFromLuma(
            luma = ByteArray(4097),
            width = 4097,
            height = 1,
            rowStride = 4097,
            pixelStride = 1,
            rotationDegrees = 0,
            maxEdgePx = 5000,
            maxBytes = 65_536L,
        )
        var fallbackCalls = 0
        val passed = readImageStreamToBoundedPng(
            input = java.io.ByteArrayInputStream(wideLowPixelPng),
            sizeHint = wideLowPixelPng.size.toLong(),
            maxEdgePx = 5000,
            maxBytes = 65_536L,
            allowDownscale = false,
        ) { _, _, _, _ ->
            fallbackCalls += 1
            error("must not decode compliant 4097x1 PNG within caller budget 5000")
        }
        assertEquals(0, fallbackCalls)
        assertArrayEquals(wideLowPixelPng, passed)
        assertEquals(4097, decodeGrayscalePngForTest(passed).width)
    }

    @Test
    fun compliantBoundedPngPassthroughAvoidsDecodeAndRejectsOversizeOrCorruptPng() {
        val validPng = encodeGrayscalePngFromLuma(
            luma = ByteArray(16 * 16) { 0x7F },
            width = 16,
            height = 16,
            rowStride = 16,
            pixelStride = 1,
            rotationDegrees = 0,
            maxEdgePx = 256,
            maxBytes = 4096L,
        )
        var fallbackCalls = 0
        val passed = readImageStreamToBoundedPng(
            input = java.io.ByteArrayInputStream(validPng),
            sizeHint = validPng.size.toLong(),
            maxEdgePx = 256,
            maxBytes = 4096L,
            allowDownscale = false,
        ) { _, _, _, _ ->
            fallbackCalls += 1
            error("must not decode or re-encode compliant bounded PNG")
        }
        assertArrayEquals(validPng, passed)
        assertEquals(0, fallbackCalls)

        // Oversize compliant PNG (exceeding maxEdgePx) fails tooLarge without decode when allowDownscale=false.
        val tooWidePng = encodeGrayscalePngFromLuma(
            luma = ByteArray(300 * 10) { 0x40 },
            width = 300,
            height = 10,
            rowStride = 300,
            pixelStride = 1,
            rotationDegrees = 0,
            maxEdgePx = 512,
            maxBytes = 8192L,
        )
        val oversizeErr = assertThrows(ImageReadException::class.java) {
            readImageStreamToBoundedPng(
                input = java.io.ByteArrayInputStream(tooWidePng),
                sizeHint = null,
                maxEdgePx = 256,
                maxBytes = 8192L,
                allowDownscale = false,
            ) { _, _, _, _ ->
                fallbackCalls += 1
                error("must not decode oversize PNG when allowDownscale=false")
            }
        }
        assertEquals("tooLarge", oversizeErr.code)
        assertEquals(0, fallbackCalls)

        // Corrupt PNG (bad CRC) is rejected with failed without passing through.
        val corruptCrcPng = validPng.copyOf().apply {
            this[15] = (this[15].toInt() xor 0xFF).toByte()
        }
        val corruptErr = assertThrows(ImageReadException::class.java) {
            readImageStreamToBoundedPng(
                input = java.io.ByteArrayInputStream(corruptCrcPng),
                sizeHint = null,
                maxEdgePx = 256,
                maxBytes = 4096L,
                allowDownscale = false,
            ) { _, _, _, _ ->
                fallbackCalls += 1
                ByteArray(0)
            }
        }
        assertEquals("failed", corruptErr.code)
        assertEquals(0, fallbackCalls)

        // Non-PNG (e.g., JPEG header) invokes decode/re-encode fallback.
        val fakeJpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte())
        val fallbackOut = byteArrayOf(1, 2, 3)
        val converted = readImageStreamToBoundedPng(
            input = java.io.ByteArrayInputStream(fakeJpeg),
            sizeHint = null,
            maxEdgePx = 256,
            maxBytes = 4096L,
            allowDownscale = false,
        ) { _, _, _, _ ->
            fallbackCalls += 1
            fallbackOut
        }
        assertEquals(1, fallbackCalls)
        assertArrayEquals(fallbackOut, converted)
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

    @Test
    fun encodeGrayscalePngFromLumaReusesScratchAndRespectsCallerBudget() {
        val scratch = LumaPngEncodeScratch()
        val luma1 = ByteArray(16 * 12) { idx -> (idx * 3).toByte() }
        val luma2 = ByteArray(16 * 12) { idx -> (255 - idx).toByte() }
        val png1 = encodeGrayscalePngFromLuma(
            luma = luma1,
            width = 16,
            height = 12,
            rowStride = 16,
            pixelStride = 1,
            rotationDegrees = 0,
            maxEdgePx = 256,
            maxBytes = 4096L,
            scratch = scratch,
        )
        val png2 = encodeGrayscalePngFromLuma(
            luma = luma2,
            width = 16,
            height = 12,
            rowStride = 16,
            pixelStride = 1,
            rotationDegrees = 0,
            maxEdgePx = 256,
            maxBytes = 4096L,
            scratch = scratch,
        )
        assertArrayEquals(luma1, decodeGrayscalePngForTest(png1).pixels)
        assertArrayEquals(luma2, decodeGrayscalePngForTest(png2).pixels)
        scratch.clear()

        // Caller maxEdgePx 8192 with 5000x1 few-pixel frame must succeed without hardcoded 4096 rejection.
        val wideLuma = ByteArray(5000) { idx -> (idx and 0xFF).toByte() }
        val widePng = encodeGrayscalePngFromLuma(
            luma = wideLuma,
            width = 5000,
            height = 1,
            rowStride = 5000,
            pixelStride = 1,
            rotationDegrees = 0,
            maxEdgePx = 8192,
            maxBytes = 65_536L,
        )
        val decodedWide = decodeGrayscalePngForTest(widePng)
        assertEquals(5000, decodedWide.width)
        assertEquals(1, decodedWide.height)
    }

    private class DirectExecutorService : java.util.concurrent.AbstractExecutorService() {
        override fun shutdown() {}
        override fun shutdownNow(): MutableList<Runnable> = mutableListOf()
        override fun isShutdown(): Boolean = false
        override fun isTerminated(): Boolean = false
        override fun awaitTermination(timeout: Long, unit: java.util.concurrent.TimeUnit): Boolean = true
        override fun execute(command: Runnable) = command.run()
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
