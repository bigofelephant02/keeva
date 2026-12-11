package tech.taicheng.keelune

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import java.io.ByteArrayOutputStream
import java.io.FileNotFoundException
import java.io.InputStream
import kotlin.math.floor

internal class ImageReadException(
    val code: String,
    val systemError: Map<String, Any>? = null,
) : RuntimeException(code)

internal fun ensureJvmPixelBudgetSafe(width: Int, height: Int) {
    val pixels = width.toLong() * height.toLong()
    if (pixels > Int.MAX_VALUE.toLong() || pixels * 4L > Int.MAX_VALUE.toLong()) {
        throw ImageReadException("tooLarge")
    }
}

internal fun validateImageBounds(width: Int, height: Int, maxEdgePx: Int) {
    if (width <= 0 || height <= 0 || maxEdgePx <= 0) {
        throw ImageReadException("failed")
    }
    if (maxOf(width, height) > maxEdgePx) {
        throw ImageReadException("tooLarge")
    }
    ensureJvmPixelBudgetSafe(width, height)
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
    val targetWidth = floor(width * scale).toInt().coerceIn(1, maxEdgePx)
    val targetHeight = floor(height * scale).toInt().coerceIn(1, maxEdgePx)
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
    while (
        (width / (sample * 2)) >= maxEdgePx ||
        (height / (sample * 2)) >= maxEdgePx ||
        ((width / sample).toLong() * (height / sample).toLong() * 4L > Int.MAX_VALUE.toLong())
    ) {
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
    ensureJvmPixelBudgetSafe(width, height)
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

internal fun mapImageReadError(
    error: Throwable,
    emptyOnNotFound: Boolean = false,
): ImageReadException {
    if (error is ImageReadException) return error
    val errno = findErrnoInChain(error)
    val detail = errno?.let { mapOf("domain" to "posix", "code" to it) }
    return when (error) {
        is SecurityException -> ImageReadException("permissionDenied", detail)
        is FileNotFoundException -> ImageReadException(if (emptyOnNotFound) "empty" else "failed", detail)
        is OutOfMemoryError -> ImageReadException("tooLarge", detail)
        else -> ImageReadException("failed", detail)
    }
}

internal fun readBoundedImageStream(
    input: InputStream,
    maxBytes: Long,
    sizeHint: Long? = null,
): ByteArray {
    if (maxBytes <= 0L) {
        throw ImageReadException("failed")
    }
    if (sizeHint != null && sizeHint > maxBytes) {
        throw ImageReadException("tooLarge")
    }
    return try {
        BoundedFileReader.read(input, maxBytes, sizeHint)
    } catch (error: FileOpException) {
        throw ImageReadException(
            if (error.code == "tooLarge") "tooLarge" else "failed",
            error.systemError,
        )
    }
}

private fun queryImageSizeHint(contentResolver: ContentResolver, uri: Uri): Long? {
    val cursor = runCatching {
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
    }.getOrNull() ?: return null
    cursor.use { c ->
        if (!c.moveToFirst()) return null
        val idx = c.getColumnIndex(OpenableColumns.SIZE)
        if (idx < 0 || c.isNull(idx)) return null
        return c.getLong(idx).takeIf { it >= 0L }
    }
}

internal fun readImageStreamToBoundedPng(
    input: InputStream,
    sizeHint: Long?,
    maxEdgePx: Int,
    maxBytes: Long,
    allowDownscale: Boolean = false,
    decodeAndEncodeFallback: (ByteArray, Int, Long, Boolean) -> ByteArray = ::decodeBitmapToBoundedPng,
): ByteArray {
    if (maxEdgePx <= 0 || maxBytes <= 0L) {
        throw ImageReadException("failed")
    }
    val rawBytes = readBoundedImageStream(input, maxBytes, sizeHint)
    var returnedRaw = false
    try {
        when (inspectBoundedPng(rawBytes, maxEdgePx, maxBytes)) {
            is PngInspectionResult.Compliant -> {
                returnedRaw = true
                return rawBytes
            }
            is PngInspectionResult.Oversize -> {
                if (!allowDownscale) {
                    throw ImageReadException("tooLarge")
                }
                return decodeAndEncodeFallback(rawBytes, maxEdgePx, maxBytes, true)
            }
            PngInspectionResult.Malformed -> throw ImageReadException("failed")
            PngInspectionResult.NotPng -> {
                return decodeAndEncodeFallback(rawBytes, maxEdgePx, maxBytes, allowDownscale)
            }
        }
    } finally {
        if (!returnedRaw) {
            rawBytes.fill(0)
        }
    }
}

private fun decodeBitmapToBoundedPng(
    rawBytes: ByteArray,
    maxEdgePx: Int,
    maxBytes: Long,
    allowDownscale: Boolean,
): ByteArray {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
        throw ImageReadException("failed")
    }
    if (!allowDownscale) {
        validateImageBounds(bounds.outWidth, bounds.outHeight, maxEdgePx)
    }

    val sampleSize = if (allowDownscale) {
        computeInSampleSize(bounds.outWidth, bounds.outHeight, maxEdgePx)
    } else {
        1
    }
    ensureJvmPixelBudgetSafe(bounds.outWidth / sampleSize, bounds.outHeight / sampleSize)
    val decodeOptions = BitmapFactory.Options().apply {
        inPreferredConfig = Bitmap.Config.ARGB_8888
        if (allowDownscale) {
            inSampleSize = sampleSize
        }
    }
    val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decodeOptions)
        ?: throw ImageReadException("failed")

    val bounded = if (allowDownscale && maxOf(decoded.width, decoded.height) > maxEdgePx) {
        val (targetW, targetH) = computeBoundedDimensions(decoded.width, decoded.height, maxEdgePx)
        ensureJvmPixelBudgetSafe(targetW, targetH)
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

internal fun readImageUriToBoundedPng(
    contentResolver: ContentResolver,
    uri: Uri,
    maxEdgePx: Int,
    maxBytes: Long,
    emptyOnNotFound: Boolean = false,
    allowDownscale: Boolean = false,
): ByteArray {
    if (maxEdgePx <= 0 || maxBytes <= 0L) {
        throw ImageReadException("failed")
    }
    val sizeHint = queryImageSizeHint(contentResolver, uri)
    if (sizeHint != null && sizeHint > maxBytes) {
        throw ImageReadException("tooLarge")
    }
    return contentResolver.openInputStream(uri)?.use { stream ->
        readImageStreamToBoundedPng(
            input = stream,
            sizeHint = sizeHint,
            maxEdgePx = maxEdgePx,
            maxBytes = maxBytes,
            allowDownscale = allowDownscale,
        )
    } ?: throw ImageReadException(if (emptyOnNotFound) "empty" else "failed")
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
