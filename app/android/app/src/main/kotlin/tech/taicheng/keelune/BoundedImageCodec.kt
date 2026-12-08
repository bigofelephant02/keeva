package tech.taicheng.keelune

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.net.Uri
import android.system.ErrnoException
import java.io.ByteArrayOutputStream
import java.io.FileNotFoundException
import java.nio.ByteBuffer
import java.util.zip.CRC32
import java.util.zip.Deflater
import kotlin.math.roundToInt

internal class ImageReadException(
    val code: String,
    val systemError: Map<String, Any>? = null,
) : RuntimeException(code)

internal fun validateImageBounds(width: Int, height: Int, maxEdgePx: Int) {
    if (width <= 0 || height <= 0 || maxEdgePx <= 0) {
        throw ImageReadException("failed")
    }
    if (maxOf(width, height) > maxEdgePx) {
        throw ImageReadException("tooLarge")
    }
}

internal fun computeBoundedDimensions(
    width: Int,
    height: Int,
    maxEdgePx: Int,
): Pair<Int, Int> {
    if (width <= 0 || height <= 0 || maxEdgePx <= 0) {
        throw ImageReadException("failed")
    }
    val longest = maxOf(width, height)
    if (longest <= maxEdgePx) {
        return width to height
    }
    val scale = maxEdgePx.toDouble() / longest.toDouble()
    val targetWidth = (width * scale).roundToInt().coerceIn(1, maxEdgePx)
    val targetHeight = (height * scale).roundToInt().coerceIn(1, maxEdgePx)
    return targetWidth to targetHeight
}

internal fun computeInSampleSize(
    width: Int,
    height: Int,
    maxEdgePx: Int,
): Int {
    if (width <= 0 || height <= 0 || maxEdgePx <= 0) {
        return 1
    }
    var sample = 1
    while ((width / (sample * 2)) >= maxEdgePx || (height / (sample * 2)) >= maxEdgePx) {
        sample *= 2
    }
    return sample
}

internal fun validateEncodedBudget(bytes: ByteArray, maxBytes: Long): ByteArray {
    if (maxBytes <= 0L) {
        bytes.fill(0)
        throw ImageReadException("failed")
    }
    if (bytes.size.toLong() > maxBytes) {
        bytes.fill(0)
        throw ImageReadException("tooLarge")
    }
    return bytes
}

internal fun lumaPlaneToGrayscaleArgb(
    luma: ByteArray,
    width: Int,
    height: Int,
    rowStride: Int,
    pixelStride: Int,
): IntArray {
    if (width <= 0 || height <= 0 || rowStride < width || pixelStride <= 0) {
        throw ImageReadException("failed")
    }
    val out = IntArray(width * height)
    for (row in 0 until height) {
        val rowOffset = row * rowStride
        val dstOffset = row * width
        for (col in 0 until width) {
            val index = rowOffset + col * pixelStride
            if (index >= luma.size) {
                throw ImageReadException("failed")
            }
            val gray = luma[index].toInt() and 0xFF
            out[dstOffset + col] = (0xFF shl 24) or (gray shl 16) or (gray shl 8) or gray
        }
    }
    return out
}

internal fun effectiveRotatedSize(
    width: Int,
    height: Int,
    rotationDegrees: Int,
): Pair<Int, Int> {
    val normalized = ((rotationDegrees % 360) + 360) % 360
    return if (normalized == 90 || normalized == 270) {
        height to width
    } else {
        width to height
    }
}

internal fun findImageErrnoInChain(error: Throwable): Int? {
    var current: Throwable? = error
    val visited = HashSet<Throwable>()
    while (current != null && visited.add(current)) {
        if (current is ErrnoException) {
            return current.errno
        }
        current = current.cause
    }
    return null
}

internal fun mapImageReadError(
    error: Throwable,
    emptyOnNotFound: Boolean = false,
): ImageReadException {
    if (error is ImageReadException) return error
    val errno = findImageErrnoInChain(error)
    val detail = errno?.let { mapOf("domain" to "posix", "code" to it) }
    return when (error) {
        is SecurityException -> ImageReadException("permissionDenied", detail)
        is FileNotFoundException -> ImageReadException(if (emptyOnNotFound) "empty" else "failed", detail)
        is OutOfMemoryError -> ImageReadException("tooLarge", detail)
        else -> ImageReadException("failed", detail)
    }
}

internal fun readImageUriToBoundedPng(
    contentResolver: ContentResolver,
    uri: Uri,
    maxEdgePx: Int,
    maxBytes: Long,
    emptyOnNotFound: Boolean = false,
    allowDownscale: Boolean = false,
): ByteArray {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    contentResolver.openInputStream(uri)?.use { stream ->
        BitmapFactory.decodeStream(stream, null, bounds)
    } ?: throw ImageReadException(if (emptyOnNotFound) "empty" else "failed")

    if (allowDownscale) {
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0 || maxEdgePx <= 0) {
            throw ImageReadException("failed")
        }
    } else {
        validateImageBounds(bounds.outWidth, bounds.outHeight, maxEdgePx)
    }

    val decodeOptions = BitmapFactory.Options().apply {
        inPreferredConfig = Bitmap.Config.ARGB_8888
        if (allowDownscale) {
            inSampleSize = computeInSampleSize(bounds.outWidth, bounds.outHeight, maxEdgePx)
        }
    }
    val decoded = contentResolver.openInputStream(uri)?.use { stream ->
        BitmapFactory.decodeStream(stream, null, decodeOptions)
    } ?: throw ImageReadException("failed")

    val bounded = if (allowDownscale && maxOf(decoded.width, decoded.height) > maxEdgePx) {
        val (targetW, targetH) = computeBoundedDimensions(decoded.width, decoded.height, maxEdgePx)
        try {
            Bitmap.createScaledBitmap(decoded, targetW, targetH, true)
        } finally {
            decoded.recycle()
        }
    } else {
        decoded
    }
    return compressBitmapToBoundedPng(bounded, maxBytes)
}

internal fun encodeGrayscalePngFromLuma(
    luma: ByteArray,
    width: Int,
    height: Int,
    rowStride: Int,
    pixelStride: Int,
    rotationDegrees: Int,
    maxEdgePx: Int,
    maxBytes: Long,
): ByteArray {
    if (width <= 0 || height <= 0 || rowStride < width || pixelStride <= 0 || maxBytes <= 0L) {
        throw ImageReadException("failed")
    }
    val minBufferBytes =
        (height.toLong() - 1L) * rowStride.toLong() +
            (width.toLong() - 1L) * pixelStride.toLong() +
            1L
    if (luma.size.toLong() < minBufferBytes) {
        throw ImageReadException("failed")
    }
    val normalizedRotation = ((rotationDegrees % 360) + 360) % 360
    if (
        normalizedRotation != 0 &&
        normalizedRotation != 90 &&
        normalizedRotation != 180 &&
        normalizedRotation != 270
    ) {
        throw ImageReadException("failed")
    }
    val (effWidth, effHeight) = effectiveRotatedSize(width, height, normalizedRotation)
    val (targetWidth, targetHeight) = computeBoundedDimensions(effWidth, effHeight, maxEdgePx)

    fun sampleRotated(rx: Int, ry: Int): Int {
        val sx: Int
        val sy: Int
        when (normalizedRotation) {
            0 -> {
                sx = rx
                sy = ry
            }
            90 -> {
                sx = ry
                sy = height - 1 - rx
            }
            180 -> {
                sx = width - 1 - rx
                sy = height - 1 - ry
            }
            else -> {
                sx = width - 1 - ry
                sy = rx
            }
        }
        return luma[sy * rowStride + sx * pixelStride].toInt() and 0xFF
    }

    val needsDownscale = targetWidth != effWidth || targetHeight != effHeight
    val x0 = if (needsDownscale) IntArray(targetWidth) else null
    val x1 = if (needsDownscale) IntArray(targetWidth) else null
    val wx = if (needsDownscale) IntArray(targetWidth) else null
    if (needsDownscale) {
        for (tx in 0 until targetWidth) {
            val srcX = ((tx + 0.5) * effWidth.toDouble() / targetWidth.toDouble() - 0.5)
                .coerceIn(0.0, (effWidth - 1).toDouble())
            val ix0 = srcX.toInt().coerceIn(0, effWidth - 1)
            val ix1 = (ix0 + 1).coerceAtMost(effWidth - 1)
            val frac = ((srcX - ix0) * 256.0).roundToInt().coerceIn(0, 256)
            x0!![tx] = ix0
            x1!![tx] = ix1
            wx!![tx] = frac
        }
    }

    val idatStream = ByteArrayOutputStream()
    val scanline = ByteArray(1 + targetWidth)
    val deflateChunk = ByteArray(8192)
    val deflater = Deflater(Deflater.DEFAULT_COMPRESSION)
    try {
        for (ty in 0 until targetHeight) {
            scanline[0] = 0 // PNG filter type 0 (None)
            if (!needsDownscale) {
                for (tx in 0 until targetWidth) {
                    scanline[1 + tx] = sampleRotated(tx, ty).toByte()
                }
            } else {
                val srcY = ((ty + 0.5) * effHeight.toDouble() / targetHeight.toDouble() - 0.5)
                    .coerceIn(0.0, (effHeight - 1).toDouble())
                val iy0 = srcY.toInt().coerceIn(0, effHeight - 1)
                val iy1 = (iy0 + 1).coerceAtMost(effHeight - 1)
                val wy = ((srcY - iy0) * 256.0).roundToInt().coerceIn(0, 256)
                val invWy = 256 - wy
                val x0Arr = x0!!
                val x1Arr = x1!!
                val wxArr = wx!!
                for (tx in 0 until targetWidth) {
                    val fWx = wxArr[tx]
                    val invWx = 256 - fWx
                    val p00 = sampleRotated(x0Arr[tx], iy0)
                    val p10 = sampleRotated(x1Arr[tx], iy0)
                    val p01 = sampleRotated(x0Arr[tx], iy1)
                    val p11 = sampleRotated(x1Arr[tx], iy1)
                    val topBlend = p00 * invWx + p10 * fWx
                    val botBlend = p01 * invWx + p11 * fWx
                    val blended = (topBlend * invWy + botBlend * wy + 32768) shr 16
                    scanline[1 + tx] = blended.coerceIn(0, 255).toByte()
                }
            }
            deflater.setInput(scanline)
            while (!deflater.needsInput()) {
                val produced = deflater.deflate(deflateChunk)
                if (produced > 0) {
                    idatStream.write(deflateChunk, 0, produced)
                }
            }
        }
        deflater.finish()
        while (!deflater.finished()) {
            val produced = deflater.deflate(deflateChunk)
            if (produced > 0) {
                idatStream.write(deflateChunk, 0, produced)
            } else {
                break
            }
        }
    } finally {
        scanline.fill(0)
        deflateChunk.fill(0)
        deflater.end()
    }

    val idatBytes = idatStream.toByteArray()
    val pngStream = ByteArrayOutputStream(idatBytes.size + 64)
    try {
        pngStream.write(PNG_SIGNATURE)
        val ihdr = ByteBuffer.allocate(13)
            .putInt(targetWidth)
            .putInt(targetHeight)
            .put(8.toByte()) // 8-bit samples
            .put(0.toByte()) // Color type 0: grayscale
            .put(0.toByte()) // Deflate compression
            .put(0.toByte()) // Adaptive filter
            .put(0.toByte()) // Non-interlaced
            .array()
        writePngChunk(pngStream, PNG_CHUNK_IHDR, ihdr)
        writePngChunk(pngStream, PNG_CHUNK_IDAT, idatBytes)
        writePngChunk(pngStream, PNG_CHUNK_IEND, PNG_EMPTY_BYTES)
    } finally {
        idatBytes.fill(0)
    }
    return validateEncodedBudget(pngStream.toByteArray(), maxBytes)
}

private val PNG_SIGNATURE = byteArrayOf(
    0x89.toByte(),
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
)
private val PNG_CHUNK_IHDR = byteArrayOf(0x49, 0x48, 0x44, 0x52)
private val PNG_CHUNK_IDAT = byteArrayOf(0x49, 0x44, 0x41, 0x54)
private val PNG_CHUNK_IEND = byteArrayOf(0x49, 0x45, 0x4E, 0x44)
private val PNG_EMPTY_BYTES = ByteArray(0)

private fun writePngChunk(out: ByteArrayOutputStream, type: ByteArray, data: ByteArray) {
    val lenBytes = ByteBuffer.allocate(4).putInt(data.size).array()
    out.write(lenBytes)
    out.write(type)
    if (data.isNotEmpty()) {
        out.write(data)
    }
    val crc = CRC32().apply {
        update(type)
        if (data.isNotEmpty()) {
            update(data)
        }
    }.value.toInt()
    val crcBytes = ByteBuffer.allocate(4).putInt(crc).array()
    out.write(crcBytes)
}

internal fun encodeGrayscalePngFromJpeg(
    jpegBytes: ByteArray,
    rotationDegrees: Int,
    maxEdgePx: Int,
    maxBytes: Long,
): ByteArray {
    try {
        if (jpegBytes.isEmpty() || maxEdgePx <= 0 || maxBytes <= 0L) {
            throw ImageReadException("failed")
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.size, bounds)
        val (effW, effH) = effectiveRotatedSize(bounds.outWidth, bounds.outHeight, rotationDegrees)
        val (targetW, targetH) = computeBoundedDimensions(effW, effH, maxEdgePx)

        val decodeOptions = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inSampleSize = computeInSampleSize(bounds.outWidth, bounds.outHeight, maxEdgePx)
        }
        val decoded = BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.size, decodeOptions)
            ?: throw ImageReadException("failed")

        val normalizedRotation = ((rotationDegrees % 360) + 360) % 360
        val rotated = if (normalizedRotation == 0) {
            decoded
        } else {
            try {
                val matrix = Matrix().apply { postRotate(normalizedRotation.toFloat()) }
                Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, false)
            } finally {
                decoded.recycle()
            }
        }

        val scaled = if (maxOf(rotated.width, rotated.height) > maxEdgePx) {
            try {
                Bitmap.createScaledBitmap(rotated, targetW, targetH, true)
            } finally {
                rotated.recycle()
            }
        } else {
            rotated
        }

        val grayscale = try {
            val out = Bitmap.createBitmap(scaled.width, scaled.height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val paint = Paint().apply {
                colorFilter = ColorMatrixColorFilter(ColorMatrix().apply { setSaturation(0f) })
            }
            canvas.drawBitmap(scaled, 0f, 0f, paint)
            out
        } finally {
            scaled.recycle()
        }
        return compressBitmapToBoundedPng(grayscale, maxBytes)
    } finally {
        jpegBytes.fill(0)
    }
}

private fun compressBitmapToBoundedPng(bitmap: Bitmap, maxBytes: Long): ByteArray {
    val output = ByteArrayOutputStream()
    try {
        if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) {
            throw ImageReadException("failed")
        }
    } finally {
        bitmap.recycle()
    }
    return validateEncodedBudget(output.toByteArray(), maxBytes)
}
