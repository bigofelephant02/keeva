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
    val (effWidth, effHeight) = effectiveRotatedSize(width, height, rotationDegrees)
    val (targetWidth, targetHeight) = computeBoundedDimensions(effWidth, effHeight, maxEdgePx)
    val pixels = lumaPlaneToGrayscaleArgb(luma, width, height, rowStride, pixelStride)
    val source = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
    val normalizedRotation = ((rotationDegrees % 360) + 360) % 360
    val rotated = if (normalizedRotation == 0) {
        source
    } else {
        try {
            val matrix = Matrix().apply { postRotate(normalizedRotation.toFloat()) }
            Bitmap.createBitmap(source, 0, 0, width, height, matrix, false)
        } finally {
            source.recycle()
        }
    }
    val bounded = if (maxOf(rotated.width, rotated.height) > maxEdgePx) {
        try {
            Bitmap.createScaledBitmap(rotated, targetWidth, targetHeight, true)
        } finally {
            rotated.recycle()
        }
    } else {
        rotated
    }
    return compressBitmapToBoundedPng(bounded, maxBytes)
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
