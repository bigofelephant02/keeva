package tech.taicheng.keelune

import java.util.zip.CRC32
import java.util.zip.Deflater
import kotlin.math.roundToInt

internal val PNG_SIGNATURE = byteArrayOf(
    0x89.toByte(),
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
)
internal val PNG_CHUNK_IHDR = byteArrayOf(0x49, 0x48, 0x44, 0x52)
internal val PNG_CHUNK_PLTE = byteArrayOf(0x50, 0x4C, 0x54, 0x45)
internal val PNG_CHUNK_IDAT = byteArrayOf(0x49, 0x44, 0x41, 0x54)
internal val PNG_CHUNK_IEND = byteArrayOf(0x49, 0x45, 0x4E, 0x44)

private const val PNG_IDAT_TRAILER_BYTES = 16L // 4B IDAT CRC + 12B IEND chunk
private const val PNG_MIN_OVERHEAD_BYTES = 41L + PNG_IDAT_TRAILER_BYTES
private val PNG_IEND_CHUNK = byteArrayOf(
    0x00, 0x00, 0x00, 0x00,
    0x49, 0x45, 0x4E, 0x44,
    0xAE.toByte(), 0x42, 0x60, 0x82.toByte(),
)

internal class LumaPngEncodeScratch {
    private var scanline = ByteArray(0)
    private val deflateChunk = ByteArray(8192)
    private var outputBuffer = ByteArray(0)
    private var x0 = IntArray(0)
    private var x1 = IntArray(0)
    private var wx = IntArray(0)

    internal fun ensureScanline(length: Int): ByteArray {
        if (scanline.size != length) {
            scanline.fill(0)
            scanline = ByteArray(length)
        }
        return scanline
    }

    internal fun borrowDeflateChunk(): ByteArray = deflateChunk

    internal fun ensureDownscaleMaps(targetWidth: Int): Triple<IntArray, IntArray, IntArray> {
        if (x0.size < targetWidth) {
            x0 = IntArray(targetWidth)
            x1 = IntArray(targetWidth)
            wx = IntArray(targetWidth)
        }
        return Triple(x0, x1, wx)
    }

    internal fun prepareOutputBuffer(initialCapacity: Int): ByteArray {
        if (outputBuffer.size < initialCapacity) {
            outputBuffer.fill(0)
            outputBuffer = ByteArray(initialCapacity)
        }
        return outputBuffer
    }

    internal fun growOutputBuffer(
        current: ByteArray,
        used: Int,
        needed: Int,
        maxCap: Int,
    ): ByteArray {
        val nextCap = minOf(maxOf(current.size.toLong() * 2L, needed.toLong()), maxCap.toLong()).toInt()
        val grown = ByteArray(nextCap)
        System.arraycopy(current, 0, grown, 0, used)
        current.fill(0, 0, used)
        outputBuffer = grown
        return grown
    }

    fun clear() {
        scanline.fill(0)
        deflateChunk.fill(0)
        outputBuffer.fill(0)
        x0.fill(0)
        x1.fill(0)
        wx.fill(0)
    }
}

internal fun readBigEndianInt(bytes: ByteArray, offset: Int): Int =
    ((bytes[offset].toInt() and 0xFF) shl 24) or
        ((bytes[offset + 1].toInt() and 0xFF) shl 16) or
        ((bytes[offset + 2].toInt() and 0xFF) shl 8) or
        (bytes[offset + 3].toInt() and 0xFF)

internal fun writeBigEndianInt(out: ByteArray, offset: Int, value: Int) {
    out[offset] = (value ushr 24).toByte()
    out[offset + 1] = (value ushr 16).toByte()
    out[offset + 2] = (value ushr 8).toByte()
    out[offset + 3] = value.toByte()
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
    scratch: LumaPngEncodeScratch = LumaPngEncodeScratch(),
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
    if (normalizedRotation != 0 && normalizedRotation != 90 && normalizedRotation != 180 && normalizedRotation != 270) {
        throw ImageReadException("failed")
    }
    val (effWidth, effHeight) = effectiveRotatedSize(width, height, normalizedRotation)
    val (targetWidth, targetHeight) = computeBoundedDimensions(effWidth, effHeight, maxEdgePx)
    if (targetWidth.toLong() + 1L > Int.MAX_VALUE.toLong()) {
        throw ImageReadException("tooLarge")
    }
    ensureJvmPixelBudgetSafe(targetWidth, targetHeight)
    if (maxBytes < PNG_MIN_OVERHEAD_BYTES) {
        throw ImageReadException("tooLarge")
    }
    val maps = buildDownscaleMaps(scratch, effWidth, targetWidth, effHeight, targetHeight)
    return deflateGrayscalePng(
        luma = luma,
        width = width,
        height = height,
        rowStride = rowStride,
        pixelStride = pixelStride,
        rotation = normalizedRotation,
        effWidth = effWidth,
        effHeight = effHeight,
        targetWidth = targetWidth,
        targetHeight = targetHeight,
        maxBytes = maxBytes,
        maps = maps,
        scratch = scratch,
    )
}

private fun buildDownscaleMaps(
    scratch: LumaPngEncodeScratch,
    effWidth: Int,
    targetWidth: Int,
    effHeight: Int,
    targetHeight: Int,
): Triple<IntArray, IntArray, IntArray>? {
    if (targetWidth == effWidth && targetHeight == effHeight) {
        return null
    }
    val maps = scratch.ensureDownscaleMaps(targetWidth)
    val (x0, x1, wx) = maps
    for (tx in 0 until targetWidth) {
        val srcX = ((tx + 0.5) * effWidth.toDouble() / targetWidth.toDouble() - 0.5)
            .coerceIn(0.0, (effWidth - 1).toDouble())
        val ix0 = srcX.toInt().coerceIn(0, effWidth - 1)
        x0[tx] = ix0
        x1[tx] = (ix0 + 1).coerceAtMost(effWidth - 1)
        wx[tx] = ((srcX - ix0) * 256.0).roundToInt().coerceIn(0, 256)
    }
    return maps
}

private fun deflateGrayscalePng(
    luma: ByteArray,
    width: Int,
    height: Int,
    rowStride: Int,
    pixelStride: Int,
    rotation: Int,
    effWidth: Int,
    effHeight: Int,
    targetWidth: Int,
    targetHeight: Int,
    maxBytes: Long,
    maps: Triple<IntArray, IntArray, IntArray>?,
    scratch: LumaPngEncodeScratch,
): ByteArray {
    val maxOutCap = minOf(maxBytes, Int.MAX_VALUE.toLong()).toInt()
    val estimatedOutCap = minOf(
        maxOutCap.toLong(),
        maxOf(PNG_MIN_OVERHEAD_BYTES + (targetWidth.toLong() * targetHeight.toLong()) / 2L, 4096L),
    ).toInt()
    var out = scratch.prepareOutputBuffer(estimatedOutCap)
    var outPos = writePngPrefixWithIhdr(out, targetWidth, targetHeight)
    val idatLenOffset = outPos
    outPos += 4
    System.arraycopy(PNG_CHUNK_IDAT, 0, out, outPos, 4)
    outPos += 4
    val idatDataStart = outPos
    val idatCrc = CRC32().apply { update(PNG_CHUNK_IDAT) }
    val scanline = scratch.ensureScanline(1 + targetWidth)
    val deflateChunk = scratch.borrowDeflateChunk()
    val deflater = Deflater(Deflater.DEFAULT_COMPRESSION)
    try {
        for (ty in 0 until targetHeight) {
            fillGrayscaleScanline(
                scanline, luma, width, height, rowStride, pixelStride,
                rotation, effWidth, effHeight, targetWidth, targetHeight, ty, maps,
            )
            deflater.setInput(scanline)
            while (!deflater.needsInput()) {
                val produced = deflater.deflate(deflateChunk)
                if (produced > 0) {
                    out = appendDeflatedChunk(out, outPos, deflateChunk, produced, maxBytes, maxOutCap, idatCrc, scratch)
                    outPos += produced
                }
            }
        }
        deflater.finish()
        while (!deflater.finished()) {
            val produced = deflater.deflate(deflateChunk)
            if (produced > 0) {
                out = appendDeflatedChunk(out, outPos, deflateChunk, produced, maxBytes, maxOutCap, idatCrc, scratch)
                outPos += produced
            } else {
                break
            }
        }
        return finalizePngBuffer(out, outPos, idatLenOffset, idatDataStart, idatCrc, maxBytes, maxOutCap, scratch)
    } finally {
        scanline.fill(0)
        deflateChunk.fill(0)
        out.fill(0, 0, outPos)
        deflater.end()
    }
}

private fun appendDeflatedChunk(
    currentOut: ByteArray,
    outPos: Int,
    deflateChunk: ByteArray,
    produced: Int,
    maxBytes: Long,
    maxOutCap: Int,
    idatCrc: CRC32,
    scratch: LumaPngEncodeScratch,
): ByteArray {
    val neededWithTrailer = outPos.toLong() + produced.toLong() + PNG_IDAT_TRAILER_BYTES
    if (neededWithTrailer > maxBytes) throw ImageReadException("tooLarge")
    val out = if (neededWithTrailer > currentOut.size.toLong()) {
        scratch.growOutputBuffer(currentOut, outPos, neededWithTrailer.toInt(), maxOutCap)
    } else {
        currentOut
    }
    System.arraycopy(deflateChunk, 0, out, outPos, produced)
    idatCrc.update(deflateChunk, 0, produced)
    return out
}

private fun finalizePngBuffer(
    currentOut: ByteArray,
    startOutPos: Int,
    idatLenOffset: Int,
    idatDataStart: Int,
    idatCrc: CRC32,
    maxBytes: Long,
    maxOutCap: Int,
    scratch: LumaPngEncodeScratch,
): ByteArray {
    var outPos = startOutPos
    val totalFinalSize = outPos.toLong() + PNG_IDAT_TRAILER_BYTES
    if (totalFinalSize > maxBytes) throw ImageReadException("tooLarge")
    val out = if (totalFinalSize > currentOut.size.toLong()) {
        scratch.growOutputBuffer(currentOut, outPos, totalFinalSize.toInt(), maxOutCap)
    } else {
        currentOut
    }
    writeBigEndianInt(out, idatLenOffset, outPos - idatDataStart)
    writeBigEndianInt(out, outPos, idatCrc.value.toInt())
    outPos += 4
    System.arraycopy(PNG_IEND_CHUNK, 0, out, outPos, PNG_IEND_CHUNK.size)
    outPos += PNG_IEND_CHUNK.size
    out.fill(0, outPos, out.size)
    return out.copyOf(outPos).also { out.fill(0, 0, outPos) }
}

private fun fillGrayscaleScanline(
    scanline: ByteArray,
    luma: ByteArray,
    width: Int,
    height: Int,
    rowStride: Int,
    pixelStride: Int,
    rotation: Int,
    effWidth: Int,
    effHeight: Int,
    targetWidth: Int,
    targetHeight: Int,
    ty: Int,
    maps: Triple<IntArray, IntArray, IntArray>?,
) {
    scanline[0] = 0
    if (maps == null) {
        if (rotation == 0 && pixelStride == 1) {
            System.arraycopy(luma, ty * rowStride, scanline, 1, targetWidth)
            return
        }
        for (tx in 0 until targetWidth) {
            scanline[1 + tx] = sampleRotatedLuma(
                luma, width, height, rowStride, pixelStride, rotation, tx, ty,
            ).toByte()
        }
        return
    }
    val (x0, x1, wx) = maps
    val srcY = ((ty + 0.5) * effHeight.toDouble() / targetHeight.toDouble() - 0.5)
        .coerceIn(0.0, (effHeight - 1).toDouble())
    val iy0 = srcY.toInt().coerceIn(0, effHeight - 1)
    val iy1 = (iy0 + 1).coerceAtMost(effHeight - 1)
    val wy = ((srcY - iy0) * 256.0).roundToInt().coerceIn(0, 256)
    val invWy = 256 - wy
    for (tx in 0 until targetWidth) {
        val fWx = wx[tx]
        val invWx = 256 - fWx
        val p00 = sampleRotatedLuma(luma, width, height, rowStride, pixelStride, rotation, x0[tx], iy0)
        val p10 = sampleRotatedLuma(luma, width, height, rowStride, pixelStride, rotation, x1[tx], iy0)
        val p01 = sampleRotatedLuma(luma, width, height, rowStride, pixelStride, rotation, x0[tx], iy1)
        val p11 = sampleRotatedLuma(luma, width, height, rowStride, pixelStride, rotation, x1[tx], iy1)
        val topBlend = p00 * invWx + p10 * fWx
        val botBlend = p01 * invWx + p11 * fWx
        scanline[1 + tx] = (((topBlend * invWy + botBlend * wy + 32768) shr 16).coerceIn(0, 255)).toByte()
    }
}

private fun sampleRotatedLuma(
    luma: ByteArray,
    width: Int,
    height: Int,
    rowStride: Int,
    pixelStride: Int,
    rotation: Int,
    rx: Int,
    ry: Int,
): Int {
    val sx: Int
    val sy: Int
    when (rotation) {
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

private fun writePngPrefixWithIhdr(out: ByteArray, width: Int, height: Int): Int {
    System.arraycopy(PNG_SIGNATURE, 0, out, 0, PNG_SIGNATURE.size)
    var pos = PNG_SIGNATURE.size
    writeBigEndianInt(out, pos, 13)
    pos += 4
    val typeStart = pos
    System.arraycopy(PNG_CHUNK_IHDR, 0, out, pos, 4)
    pos += 4
    writeBigEndianInt(out, pos, width)
    pos += 4
    writeBigEndianInt(out, pos, height)
    pos += 4
    out[pos++] = 8
    out[pos++] = 0
    out[pos++] = 0
    out[pos++] = 0
    out[pos++] = 0
    val crc = CRC32().apply { update(out, typeStart, 17) }.value.toInt()
    writeBigEndianInt(out, pos, crc)
    return pos + 4
}
