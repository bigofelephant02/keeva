package tech.taicheng.keelune

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.webkit.MimeTypeMap
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.util.Locale

internal class FileOpException(
    val code: String,
    val systemError: Map<String, Any>? = null,
) : RuntimeException(code)

internal data class FileIdentityValue(
    val scope: String,
    val value: String,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "scope" to scope,
        "value" to value,
    )
}

internal data class SafDocumentMeta(
    val displayName: String?,
    val writable: Boolean?,
    val sizeBytes: Long?,
)

internal sealed interface SafPickerRequest {
    data class Open(val extensions: List<String>) : SafPickerRequest
    data class Save(val suggestedName: String, val extensions: List<String>) : SafPickerRequest
}

internal fun interface SafPickerGateway {
    fun launch(request: SafPickerRequest, onResult: (String?) -> Unit)
}

internal interface SafWriteHandle {
    fun writeAndSync(bytes: ByteArray)
    fun readIdentity(): FileIdentityValue?
    fun close()
}

internal interface SafTransport {
    fun isValidContentUri(reference: String): Boolean
    fun takePersistablePermission(uriString: String, requestWrite: Boolean): Boolean?
    fun releasePersistablePermission(uriString: String)
    fun queryMeta(uriString: String): SafDocumentMeta
    fun ensureZeroByteTarget(uriString: String)
    fun readBounded(uriString: String, maxBytes: Long): Map<String, Any?>
    fun openNewWriteHandle(uriString: String): SafWriteHandle
    fun openReplaceHandle(uriString: String): SafWriteHandle
    fun readIdentityAndMeta(uriString: String): Pair<FileIdentityValue?, SafDocumentMeta>
    fun deleteIfEmpty(uriString: String)
}

private fun defaultMimeLookup(): (String) -> String? = { ext ->
    MimeTypeMap.getSingleton()?.getMimeTypeFromExtension(ext)
}

private fun mapKnownExtensions(
    extensions: List<String>,
    mimeLookup: (String) -> String?,
): List<String>? {
    if (extensions.isEmpty()) return null
    val mapped = ArrayList<String>(extensions.size)
    for (raw in extensions) {
        val normalized = raw.trim().removePrefix(".").lowercase(Locale.ROOT)
        if (normalized.isEmpty()) return null
        val mime = mimeLookup(normalized)?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        mapped.add(mime)
    }
    return mapped
}

internal fun mimeTypesForOpen(
    extensions: List<String>,
    mimeLookup: (String) -> String? = defaultMimeLookup(),
): Array<String> {
    val mapped = mapKnownExtensions(extensions, mimeLookup) ?: return arrayOf("*/*")
    return mapped.distinct().toTypedArray()
}

internal fun mimeTypeForSave(
    extensions: List<String>,
    mimeLookup: (String) -> String? = defaultMimeLookup(),
): String {
    val mapped = mapKnownExtensions(extensions, mimeLookup) ?: return "application/octet-stream"
    return mapped.first()
}

internal fun formatFileIdentity(
    authority: String?,
    documentId: String?,
    dev: Long?,
    ino: Long?,
): FileIdentityValue? {
    if (authority.isNullOrBlank() || documentId.isNullOrBlank()) {
        return null
    }
    val formatted = if (dev != null && ino != null && dev != 0L && ino != 0L) {
        "$documentId:$dev:$ino"
    } else {
        documentId
    }
    return FileIdentityValue(scope = authority, value = formatted)
}

private class AndroidSafWriteHandle(
    private val pfd: ParcelFileDescriptor,
    private val identityProvider: () -> FileIdentityValue?,
) : SafWriteHandle {
    override fun writeAndSync(bytes: ByteArray) {
        val output = FileOutputStream(pfd.fileDescriptor)
        output.write(bytes)
        output.flush()
        pfd.fileDescriptor.sync()
    }

    override fun readIdentity(): FileIdentityValue? = identityProvider()

    override fun close() {
        pfd.close()
    }
}

internal class ContentResolverSafTransport(
    private val contentResolver: ContentResolver,
) : SafTransport {

    override fun isValidContentUri(reference: String): Boolean {
        if (reference.isBlank()) return false
        val uri = Uri.parse(reference) ?: return false
        return ContentResolver.SCHEME_CONTENT.equals(uri.scheme, ignoreCase = true) &&
            !uri.authority.isNullOrBlank()
    }

    private fun parseContentUri(reference: String): Uri {
        if (!isValidContentUri(reference)) {
            throw FileOpException("invalidReference")
        }
        return Uri.parse(reference)!!
    }

    override fun takePersistablePermission(uriString: String, requestWrite: Boolean): Boolean? {
        val uri = parseContentUri(uriString)
        val readWriteFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        if (requestWrite) {
            try {
                contentResolver.takePersistableUriPermission(uri, readWriteFlags)
                return true
            } catch (_: SecurityException) {
                // Fall back to persistable read-only permission when write cannot be persisted.
            }
        }
        try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            return false
        } catch (_: SecurityException) {
            return persistedWriteFlag(uri)
        }
    }

    override fun releasePersistablePermission(uriString: String) {
        if (!isValidContentUri(uriString)) return
        val uri = Uri.parse(uriString) ?: return
        val readWriteFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            contentResolver.releasePersistableUriPermission(uri, readWriteFlags)
        } catch (_: SecurityException) {
            try {
                contentResolver.releasePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            } catch (_: Throwable) {
                // Best-effort release.
            }
        } catch (_: Throwable) {
            // Best-effort release.
        }
    }

    private fun persistedWriteFlag(uri: Uri): Boolean? {
        val permissions = runCatching { contentResolver.persistedUriPermissions }.getOrNull()
            ?: return null
        val match = permissions.firstOrNull { it.uri == uri } ?: return null
        return match.isWritePermission
    }

    private fun queryRawColumns(uri: Uri): Triple<String?, Long?, Int?> {
        val projection = arrayOf(
            OpenableColumns.DISPLAY_NAME,
            OpenableColumns.SIZE,
            DocumentsContract.Document.COLUMN_FLAGS,
        )
        val cursor = try {
            contentResolver.query(uri, projection, null, null, null)
        } catch (_: IllegalArgumentException) {
            runCatching { contentResolver.query(uri, null, null, null, null) }.getOrNull()
        }
        cursor?.use { c ->
            if (!c.moveToFirst()) return Triple(null, null, null)
            val nameIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            val sizeIdx = c.getColumnIndex(OpenableColumns.SIZE)
            val flagsIdx = c.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS)
            val name = if (nameIdx >= 0 && !c.isNull(nameIdx)) c.getString(nameIdx) else null
            val size = if (sizeIdx >= 0 && !c.isNull(sizeIdx)) c.getLong(sizeIdx) else null
            val flags = if (flagsIdx >= 0 && !c.isNull(flagsIdx)) c.getInt(flagsIdx) else null
            return Triple(name, size, flags)
        }
        return Triple(null, null, null)
    }

    private fun resolveWritable(uri: Uri, flags: Int?, persistedOverride: Boolean? = null): Boolean? {
        val supportsWrite = flags?.let {
            (it and DocumentsContract.Document.FLAG_SUPPORTS_WRITE) != 0
        }
        if (supportsWrite == false) {
            return false
        }
        val persisted = persistedOverride ?: persistedWriteFlag(uri)
        if (persisted != null) {
            return persisted
        }
        return supportsWrite
    }

    override fun queryMeta(uriString: String): SafDocumentMeta {
        val uri = parseContentUri(uriString)
        val (rawName, size, flags) = queryRawColumns(uri)
        val displayName = rawName?.trim()?.takeIf { it.isNotEmpty() }
        return SafDocumentMeta(
            displayName = displayName,
            writable = resolveWritable(uri, flags),
            sizeBytes = size,
        )
    }

    override fun ensureZeroByteTarget(uriString: String) {
        val uri = parseContentUri(uriString)
        val (_, queriedSize, _) = queryRawColumns(uri)
        if (queriedSize != null && queriedSize > 0L) {
            throw FileOpException("alreadyExists")
        }
        val pfd = contentResolver.openFileDescriptor(uri, "r")
            ?: throw FileOpException("notFound")
        pfd.use { descriptor ->
            val statSize = descriptor.statSize
            if (statSize > 0L) {
                throw FileOpException("alreadyExists")
            }
            if (statSize < 0L) {
                val firstByte = FileInputStream(descriptor.fileDescriptor).read()
                if (firstByte >= 0) {
                    throw FileOpException("alreadyExists")
                }
            }
        }
    }

    private fun extractIdentity(uri: Uri, pfd: ParcelFileDescriptor): FileIdentityValue? {
        val authority = uri.authority
        val documentId = try {
            DocumentsContract.getDocumentId(uri)
        } catch (_: Throwable) {
            null
        }
        if (authority == "com.android.externalstorage.documents") {
            val stat = try {
                Os.fstat(pfd.fileDescriptor)
            } catch (_: ErrnoException) {
                null
            }
            if (stat != null && OsConstants.S_ISREG(stat.st_mode)) {
                return formatFileIdentity(authority, documentId, stat.st_dev, stat.st_ino)
            }
        }
        return formatFileIdentity(authority, documentId, null, null)
    }

    override fun readBounded(uriString: String, maxBytes: Long): Map<String, Any?> {
        val uri = parseContentUri(uriString)
        val (_, reportedSize, flags) = queryRawColumns(uri)
        val writable = resolveWritable(uri, flags)
        if (reportedSize != null && reportedSize > maxBytes) {
            throw FileOpException("tooLarge")
        }
        val pfd = contentResolver.openFileDescriptor(uri, "r")
            ?: throw FileOpException("notFound")
        val (identity, bytes) = pfd.use { descriptor ->
            val id = extractIdentity(uri, descriptor)
            val data = FileInputStream(descriptor.fileDescriptor).use { input ->
                BoundedFileReader.read(input, maxBytes, reportedSize)
            }
            id to data
        }
        return mapOf(
            "bytes" to bytes,
            "identity" to identity?.toMap(),
            "writable" to writable,
        )
    }

    private fun openWithFallbackModes(uri: Uri, modes: List<String>): ParcelFileDescriptor {
        var lastError: Throwable? = null
        for (index in modes.indices) {
            val mode = modes[index]
            try {
                return contentResolver.openFileDescriptor(uri, mode)
                    ?: throw FileOpException("notFound")
            } catch (error: IllegalArgumentException) {
                lastError = error
                if (index == modes.lastIndex) throw error
            } catch (error: UnsupportedOperationException) {
                lastError = error
                if (index == modes.lastIndex) throw error
            } catch (error: FileNotFoundException) {
                lastError = error
                if (index == modes.lastIndex) throw error
            }
        }
        throw lastError ?: FileOpException("io")
    }

    override fun openNewWriteHandle(uriString: String): SafWriteHandle {
        val uri = parseContentUri(uriString)
        val pfd = openWithFallbackModes(uri, listOf("rw", "w"))
        return AndroidSafWriteHandle(pfd) { extractIdentity(uri, pfd) }
    }

    override fun openReplaceHandle(uriString: String): SafWriteHandle {
        val uri = parseContentUri(uriString)
        val pfd = openWithFallbackModes(uri, listOf("rwt", "wt"))
        return AndroidSafWriteHandle(pfd) { extractIdentity(uri, pfd) }
    }

    override fun readIdentityAndMeta(
        uriString: String,
    ): Pair<FileIdentityValue?, SafDocumentMeta> {
        val uri = parseContentUri(uriString)
        val meta = queryMeta(uriString)
        val pfd = contentResolver.openFileDescriptor(uri, "r")
            ?: throw FileOpException("notFound")
        val identity = pfd.use { descriptor -> extractIdentity(uri, descriptor) }
        return identity to meta
    }

    override fun deleteIfEmpty(uriString: String) {
        if (!isValidContentUri(uriString)) return
        val uri = Uri.parse(uriString) ?: return
        try {
            val (_, size, _) = queryRawColumns(uri)
            if (size == null || size <= 0L) {
                DocumentsContract.deleteDocument(contentResolver, uri)
            }
        } catch (_: Throwable) {
            // Best-effort delete for unused 0-byte placeholder.
        }
    }
}
