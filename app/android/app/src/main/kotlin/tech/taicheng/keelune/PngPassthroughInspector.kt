package tech.taicheng.keelune

import java.util.zip.CRC32

internal sealed interface PngInspectionResult {
    data object NotPng : PngInspectionResult
    data class Compliant(val width: Int, val height: Int) : PngInspectionResult
    data class Oversize(val width: Int, val height: Int) : PngInspectionResult
    data object Malformed : PngInspectionResult
}

private data class PngHeaderInfo(
    val width: Int,
    val height: Int,
    val bitDepth: Int,
    val colorType: Int,
)

internal fun inspectBoundedPng(
    bytes: ByteArray,
    maxEdgePx: Int,
    maxBytes: Long,
): PngInspectionResult {
    if (bytes.size < PNG_SIGNATURE.size || !PNG_SIGNATURE.indices.all { bytes[it] == PNG_SIGNATURE[it] }) {
        return PngInspectionResult.NotPng
    }
    if (bytes.size.toLong() > maxBytes) {
        return PngInspectionResult.Oversize(0, 0)
    }
    val header = scanPngHeaderAndChunks(bytes) ?: return PngInspectionResult.Malformed
    val pixels = header.width.toLong() * header.height.toLong()
    if (
        maxOf(header.width, header.height) > maxEdgePx ||
        pixels > Int.MAX_VALUE.toLong() ||
        pixels * 4L > Int.MAX_VALUE.toLong()
    ) {
        return PngInspectionResult.Oversize(header.width, header.height)
    }
    return PngInspectionResult.Compliant(header.width, header.height)
}

private fun scanPngHeaderAndChunks(bytes: ByteArray): PngHeaderInfo? {
    var offset = PNG_SIGNATURE.size
    var header: PngHeaderInfo? = null
    var sawPlte = false
    var sawIdat = false
    var sawIend = false
    val crc = CRC32()

    while (offset < bytes.size) {
        if (sawIend || offset + 12 > bytes.size) return null
        val length = readBigEndianInt(bytes, offset)
        if (length < 0 || length.toLong() > bytes.size - offset - 12L) return null
        val typeStart = offset + 4
        val dataStart = offset + 8
        val crcStart = dataStart + length
        crc.reset()
        crc.update(bytes, typeStart, 4 + length)
        val expectedCrc = readBigEndianInt(bytes, crcStart).toLong() and 0xFFFFFFFFL
        if (crc.value != expectedCrc) return null

        val isIhdr = matchesChunkType(bytes, typeStart, PNG_CHUNK_IHDR)
        if (header == null) {
            if (!isIhdr || length != 13) return null
            header = parsePngIhdr(bytes, dataStart) ?: return null
        } else {
            if (isIhdr) return null
            if (matchesChunkType(bytes, typeStart, PNG_CHUNK_PLTE)) sawPlte = true
            if (matchesChunkType(bytes, typeStart, PNG_CHUNK_IDAT)) sawIdat = true
            if (matchesChunkType(bytes, typeStart, PNG_CHUNK_IEND)) {
                if (length != 0) return null
                sawIend = true
            }
        }
        offset = crcStart + 4
    }
    if (header == null || !sawIdat || !sawIend || (header.colorType == 3 && !sawPlte)) {
        return null
    }
    return header
}

private fun parsePngIhdr(bytes: ByteArray, dataStart: Int): PngHeaderInfo? {
    val width = readBigEndianInt(bytes, dataStart)
    val height = readBigEndianInt(bytes, dataStart + 4)
    val bitDepth = bytes[dataStart + 8].toInt() and 0xFF
    val colorType = bytes[dataStart + 9].toInt() and 0xFF
    val compression = bytes[dataStart + 10].toInt() and 0xFF
    val filter = bytes[dataStart + 11].toInt() and 0xFF
    val interlace = bytes[dataStart + 12].toInt() and 0xFF
    if (
        width <= 0 ||
        height <= 0 ||
        compression != 0 ||
        filter != 0 ||
        (interlace != 0 && interlace != 1) ||
        !isValidPngColorFormat(colorType, bitDepth)
    ) {
        return null
    }
    return PngHeaderInfo(width, height, bitDepth, colorType)
}

private fun isValidPngColorFormat(colorType: Int, bitDepth: Int): Boolean = when (colorType) {
    0 -> bitDepth == 1 || bitDepth == 2 || bitDepth == 4 || bitDepth == 8 || bitDepth == 16
    2, 4, 6 -> bitDepth == 8 || bitDepth == 16
    3 -> bitDepth == 1 || bitDepth == 2 || bitDepth == 4 || bitDepth == 8
    else -> false
}

private fun matchesChunkType(bytes: ByteArray, offset: Int, type: ByteArray): Boolean =
    bytes[offset] == type[0] &&
        bytes[offset + 1] == type[1] &&
        bytes[offset + 2] == type[2] &&
        bytes[offset + 3] == type[3]
