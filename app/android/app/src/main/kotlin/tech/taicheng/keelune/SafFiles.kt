package tech.taicheng.keelune

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.InputStream
import java.util.Collections
import java.util.IdentityHashMap
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executor
import java.util.concurrent.ExecutorService
import java.util.concurrent.atomic.AtomicBoolean

internal class FileOpException(
    val code: String,
    val systemError: Map<String, Any>? = null,
) : RuntimeException(code)

internal interface FilePort {
    fun pickOpenFile(extensions: List<String>, callback: (Result<Map<String, Any?>?>) -> Unit)
    fun pickSaveFile(suggestedName: String, extensions: List<String>, callback: (Result<Map<String, Any?>?>) -> Unit)
    fun releaseReference(reference: String, callback: (Result<Unit>) -> Unit)
    fun readFile(reference: String, maxBytes: Long, callback: (Result<Map<String, Any?>>) -> Unit)
    fun atomicReplace(reference: String, bytes: ByteArray, callback: (Result<Map<String, Any>?>) -> Unit)
    fun writeNewFile(grant: String, bytes: ByteArray, callback: (Result<Map<String, Any?>>) -> Unit)
    fun discardSaveGrant(grant: String, callback: (Result<Unit>) -> Unit)
}

internal data class FileIdentityValue(
    val scope: String,
    val value: String,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "scope" to scope,
        "value" to value,
    )
}

private val STANDARD_MIME_TYPES: Map<String, String> = mapOf(
    "png" to "image/png",
    "jpg" to "image/jpeg",
    "jpeg" to "image/jpeg",
    "webp" to "image/webp",
    "txt" to "text/plain",
    "json" to "application/json",
    "xml" to "application/xml",
)

private fun mapKnownExtensions(extensions: List<String>): List<String>? {
    if (extensions.isEmpty()) return null
    val mapped = ArrayList<String>(extensions.size)
    for (raw in extensions) {
        val normalized = raw.trim().removePrefix(".").lowercase(Locale.ROOT)
        if (normalized.isEmpty()) return null
        val mime = STANDARD_MIME_TYPES[normalized] ?: return null
        mapped.add(mime)
    }
    return mapped
}

internal fun mimeTypesForOpen(extensions: List<String>): Array<String> {
    val mapped = mapKnownExtensions(extensions) ?: return arrayOf("*/*")
    return mapped.distinct().toTypedArray()
}

internal fun mimeTypeForSave(extensions: List<String>): String {
    val mapped = mapKnownExtensions(extensions) ?: return "application/octet-stream"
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

internal object BoundedFileReader {
    private const val CHUNK_SIZE = 64 * 1024

    fun read(input: InputStream, maxBytes: Long): ByteArray {
        if (maxBytes < 0L) {
            throw FileOpException("io")
        }
        val buffer = ByteArray(CHUNK_SIZE)
        val chunks = ArrayList<ByteArray>()
        var total = 0L
        try {
            while (true) {
                val remaining = maxBytes - total
                val probeLimit = minOf(buffer.size.toLong(), remaining + 1L).toInt()
                val count = input.read(buffer, 0, probeLimit)
                if (count < 0) {
                    break
                }
                if (count == 0) {
                    continue
                }
                if (count.toLong() > remaining) {
                    throw FileOpException("tooLarge")
                }
                val nextTotal = total + count.toLong()
                if (nextTotal > Int.MAX_VALUE.toLong()) {
                    throw FileOpException("tooLarge")
                }
                chunks.add(buffer.copyOf(count))
                total = nextTotal
            }
            val result = ByteArray(total.toInt())
            var offset = 0
            for (chunk in chunks) {
                System.arraycopy(chunk, 0, result, offset, chunk.size)
                offset += chunk.size
            }
            return result
        } finally {
            buffer.fill(0)
            for (chunk in chunks) {
                chunk.fill(0)
            }
        }
    }
}

internal class SaveGrantStore {
    private val lock = Any()
    private val grants = HashMap<String, String>()
    private val activeUris = HashSet<String>()

    fun register(uriString: String): String {
        if (uriString.isBlank()) {
            throw FileOpException("invalidReference")
        }
        synchronized(lock) {
            if (!activeUris.add(uriString)) {
                throw FileOpException("alreadyExists")
            }
            val grant = UUID.randomUUID().toString()
            grants[grant] = uriString
            return grant
        }
    }

    fun take(grant: String): String {
        synchronized(lock) {
            val uriString = grants.remove(grant) ?: throw FileOpException("notFound")
            activeUris.remove(uriString)
            return uriString
        }
    }

    fun discard(grant: String): String? {
        synchronized(lock) {
            val uriString = grants.remove(grant) ?: return null
            activeUris.remove(uriString)
            return uriString
        }
    }
}

internal fun findErrnoInChain(error: Throwable): Int? {
    val visited = Collections.newSetFromMap(IdentityHashMap<Throwable, Boolean>())
    var current: Throwable? = error
    var depth = 0
    while (current != null && depth < 32 && visited.add(current)) {
        if (current is ErrnoException) {
            return current.errno
        }
        current = current.cause
        depth += 1
    }
    return null
}

internal fun mapPosixDetail(
    error: Throwable,
    errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
): Map<String, Any>? {
    val errno = errnoLookup(error) ?: return null
    return mapOf(
        "domain" to "posix",
        "code" to errno,
    )
}

internal fun mapFileOpError(
    error: Throwable,
    writeStarted: Boolean = false,
    errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
): FileOpException {
    val detail = mapPosixDetail(error, errnoLookup)
    if (writeStarted) {
        val preservedDetail = (error as? FileOpException)?.systemError ?: detail
        return FileOpException("outcomeUncertain", preservedDetail)
    }
    if (error is FileOpException) {
        return error
    }
    val errno = errnoLookup(error)
    if (errno != null) {
        val kind = when (errno) {
            OsConstants.ENOENT, OsConstants.ENOTDIR -> "notFound"
            OsConstants.EACCES, OsConstants.EPERM, OsConstants.EROFS -> "permissionDenied"
            OsConstants.EEXIST -> "alreadyExists"
            OsConstants.EFBIG, OsConstants.EMSGSIZE -> "tooLarge"
            OsConstants.ELOOP -> "invalidReference"
            OsConstants.ENOTSUP, OsConstants.ENOSYS, OsConstants.EXDEV -> "unsupported"
            else -> "io"
        }
        return FileOpException(kind, detail)
    }
    val kind = when (error) {
        is FileNotFoundException -> "notFound"
        is SecurityException -> "permissionDenied"
        is IllegalArgumentException -> "invalidReference"
        is UnsupportedOperationException -> "unsupported"
        else -> "io"
    }
    return FileOpException(kind, detail)
}

internal object SafWriteStateMachine {
    fun <T> executeNewWrite(
        bytes: ByteArray,
        verifyZeroSize: () -> Unit,
        openTarget: () -> T,
        writeAndSync: (T, ByteArray) -> Unit,
        finalizeTarget: (T) -> Map<String, Any?>,
        closeTarget: (T) -> Unit,
        errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
    ): Map<String, Any?> {
        var writeStarted = false
        try {
            verifyZeroSize()
            val handle = openTarget()
            var closed = false
            try {
                writeStarted = true
                writeAndSync(handle, bytes)
                closeTarget(handle)
                closed = true
                return finalizeTarget(handle)
            } finally {
                if (!closed) {
                    runCatching { closeTarget(handle) }
                }
            }
        } catch (error: Throwable) {
            throw mapFileOpError(error, writeStarted = writeStarted, errnoLookup = errnoLookup)
        } finally {
            bytes.fill(0)
        }
    }

    fun <T> executeReplace(
        bytes: ByteArray,
        openTarget: () -> T,
        writeAndSync: (T, ByteArray) -> FileIdentityValue?,
        closeTarget: (T) -> Unit,
        errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
    ): Map<String, Any>? {
        var writeStarted = false
        try {
            val handle = openTarget()
            var closed = false
            try {
                writeStarted = true
                val identity = writeAndSync(handle, bytes)
                closeTarget(handle)
                closed = true
                return identity?.toMap()
            } finally {
                if (!closed) {
                    runCatching { closeTarget(handle) }
                }
            }
        } catch (error: Throwable) {
            throw mapFileOpError(error, writeStarted = writeStarted, errnoLookup = errnoLookup)
        } finally {
            bytes.fill(0)
        }
    }
}

internal data class SafDocumentMeta(
    val displayName: String,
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
    fun queryMeta(uriString: String, fallbackName: String): SafDocumentMeta
    fun ensureZeroByteTarget(uriString: String)
    fun readBounded(uriString: String, maxBytes: Long): Map<String, Any?>
    fun openNewWriteHandle(uriString: String): SafWriteHandle
    fun openReplaceHandle(uriString: String): SafWriteHandle
    fun readIdentityAndMeta(uriString: String, fallbackName: String): Pair<FileIdentityValue?, SafDocumentMeta>
    fun deleteIfEmpty(uriString: String)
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

private class ContentResolverSafTransport(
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

    override fun queryMeta(uriString: String, fallbackName: String): SafDocumentMeta {
        val uri = parseContentUri(uriString)
        val (rawName, size, flags) = queryRawColumns(uri)
        val displayName = rawName?.takeIf { it.isNotBlank() }
            ?: uri.lastPathSegment?.takeIf { it.isNotBlank() }
            ?: fallbackName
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
        val (_, _, flags) = queryRawColumns(uri)
        val writable = resolveWritable(uri, flags)
        val pfd = contentResolver.openFileDescriptor(uri, "r")
            ?: throw FileOpException("notFound")
        val (identity, bytes) = pfd.use { descriptor ->
            val id = extractIdentity(uri, descriptor)
            val data = FileInputStream(descriptor.fileDescriptor).use { input ->
                BoundedFileReader.read(input, maxBytes)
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
        fallbackName: String,
    ): Pair<FileIdentityValue?, SafDocumentMeta> {
        val uri = parseContentUri(uriString)
        val meta = queryMeta(uriString, fallbackName)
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

internal fun createOpenDocumentIntent(extensions: List<String>): Intent {
    val mimeTypes = mimeTypesForOpen(extensions)
    return Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
        addCategory(Intent.CATEGORY_OPENABLE)
        type = if (mimeTypes.size == 1) mimeTypes[0] else "*/*"
        if (!(mimeTypes.size == 1 && mimeTypes[0] == "*/*")) {
            putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes)
        }
        addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
    }
}

internal fun createSaveDocumentIntent(suggestedName: String, extensions: List<String>): Intent {
    return Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
        addCategory(Intent.CATEGORY_OPENABLE)
        type = mimeTypeForSave(extensions)
        putExtra(Intent.EXTRA_TITLE, suggestedName)
        addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
    }
}

internal class SafFileService internal constructor(
    private val transport: SafTransport,
    private val executor: Executor,
    private val mainPoster: (Runnable) -> Unit,
    private val pickerGateway: SafPickerGateway,
    private val saveGrantStore: SaveGrantStore = SaveGrantStore(),
    private val errnoLookup: (Throwable) -> Int? = ::findErrnoInChain,
) : FilePort {

    constructor(
        contentResolver: ContentResolver,
        executor: ExecutorService,
        mainHandler: Handler = Handler(Looper.getMainLooper()),
        pickerLauncher: (Intent, (Uri?) -> Unit) -> Unit,
    ) : this(
        transport = ContentResolverSafTransport(contentResolver),
        executor = executor,
        mainPoster = { runnable -> mainHandler.post(runnable) },
        pickerGateway = SafPickerGateway { request, onResult ->
            val intent = when (request) {
                is SafPickerRequest.Open -> createOpenDocumentIntent(request.extensions)
                is SafPickerRequest.Save -> createSaveDocumentIntent(request.suggestedName, request.extensions)
            }
            pickerLauncher(intent) { uri ->
                onResult(uri?.normalizeScheme()?.toString())
            }
        },
    )

    private val pickerInFlight = AtomicBoolean(false)

    private fun <T> runAsync(
        callback: (Result<T>) -> Unit,
        writeStarted: Boolean = false,
        onDispatchFailure: (() -> Unit)? = null,
        work: () -> T,
    ) {
        try {
            executor.execute {
                val result = try {
                    Result.success(work())
                } catch (error: Throwable) {
                    Result.failure(
                        mapFileOpError(
                            error,
                            writeStarted = writeStarted,
                            errnoLookup = errnoLookup,
                        ),
                    )
                }
                mainPoster(Runnable { callback(result) })
            }
        } catch (error: Throwable) {
            onDispatchFailure?.invoke()
            mainPoster(
                Runnable {
                    callback(
                        Result.failure(
                            mapFileOpError(
                                error,
                                writeStarted = writeStarted,
                                errnoLookup = errnoLookup,
                            ),
                        ),
                    )
                },
            )
        }
    }

    private fun launchPicker(
        request: SafPickerRequest,
        onCancel: () -> Unit,
        onCancelledOrError: (Throwable) -> Unit,
        onUri: (String) -> Unit,
    ) {
        if (!pickerInFlight.compareAndSet(false, true)) {
            onCancelledOrError(FileOpException("io"))
            return
        }
        val completed = AtomicBoolean(false)
        try {
            pickerGateway.launch(request) { uriString ->
                if (!completed.compareAndSet(false, true)) return@launch
                pickerInFlight.set(false)
                if (uriString.isNullOrBlank()) {
                    onCancel()
                } else {
                    onUri(uriString)
                }
            }
        } catch (error: Throwable) {
            if (completed.compareAndSet(false, true)) {
                pickerInFlight.set(false)
                onCancelledOrError(mapFileOpError(error, errnoLookup = errnoLookup))
            }
        }
    }

    override fun pickOpenFile(
        extensions: List<String>,
        callback: (Result<Map<String, Any?>?>) -> Unit,
    ) {
        launchPicker(
            request = SafPickerRequest.Open(extensions),
            onCancel = { callback(Result.success(null)) },
            onCancelledOrError = { error -> callback(Result.failure(error)) },
            onUri = { uriString ->
                runAsync(callback) {
                    val persistedWrite = transport.takePersistablePermission(uriString, requestWrite = true)
                    val meta = transport.queryMeta(uriString, fallbackName = "document")
                    val writable = if (meta.writable == false) false else persistedWrite ?: meta.writable
                    mapOf(
                        "reference" to uriString,
                        "displayName" to meta.displayName,
                        "directory" to null,
                        "writable" to writable,
                    )
                }
            },
        )
    }

    override fun pickSaveFile(
        suggestedName: String,
        extensions: List<String>,
        callback: (Result<Map<String, Any?>?>) -> Unit,
    ) {
        launchPicker(
            request = SafPickerRequest.Save(suggestedName, extensions),
            onCancel = { callback(Result.success(null)) },
            onCancelledOrError = { error -> callback(Result.failure(error)) },
            onUri = { uriString ->
                runAsync(callback) {
                    transport.ensureZeroByteTarget(uriString)
                    val grant = saveGrantStore.register(uriString)
                    val meta = try {
                        transport.queryMeta(
                            uriString,
                            fallbackName = suggestedName.ifBlank { "document" },
                        )
                    } catch (error: Throwable) {
                        saveGrantStore.discard(grant)
                        throw error
                    }
                    mapOf(
                        "token" to grant,
                        "displayName" to meta.displayName,
                        "directory" to null,
                    )
                }
            },
        )
    }

    override fun releaseReference(reference: String, callback: (Result<Unit>) -> Unit) {
        runAsync(callback) {
            transport.releasePersistablePermission(reference)
        }
    }

    override fun readFile(
        reference: String,
        maxBytes: Long,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        if (!transport.isValidContentUri(reference)) {
            callback(Result.failure(FileOpException("invalidReference")))
            return
        }
        if (maxBytes < 0L) {
            callback(Result.failure(FileOpException("io")))
            return
        }
        runAsync(callback) {
            transport.readBounded(reference, maxBytes)
        }
    }

    override fun atomicReplace(
        reference: String,
        bytes: ByteArray,
        callback: (Result<Map<String, Any>?>) -> Unit,
    ) {
        if (!transport.isValidContentUri(reference)) {
            bytes.fill(0)
            callback(Result.failure(FileOpException("invalidReference")))
            return
        }
        runAsync(callback, onDispatchFailure = { bytes.fill(0) }) {
            SafWriteStateMachine.executeReplace(
                bytes = bytes,
                openTarget = { transport.openReplaceHandle(reference) },
                writeAndSync = { handle, payload ->
                    handle.writeAndSync(payload)
                    handle.readIdentity()
                },
                closeTarget = { handle -> handle.close() },
                errnoLookup = errnoLookup,
            )
        }
    }

    override fun writeNewFile(
        grant: String,
        bytes: ByteArray,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        val uriString = try {
            saveGrantStore.take(grant)
        } catch (error: Throwable) {
            bytes.fill(0)
            callback(Result.failure(mapFileOpError(error, errnoLookup = errnoLookup)))
            return
        }
        runAsync(callback, onDispatchFailure = { bytes.fill(0) }) {
            SafWriteStateMachine.executeNewWrite(
                bytes = bytes,
                verifyZeroSize = { transport.ensureZeroByteTarget(uriString) },
                openTarget = { transport.openNewWriteHandle(uriString) },
                writeAndSync = { handle, payload -> handle.writeAndSync(payload) },
                finalizeTarget = {
                    transport.takePersistablePermission(uriString, requestWrite = true)
                    val (identity, meta) = transport.readIdentityAndMeta(
                        uriString,
                        fallbackName = "document",
                    )
                    mapOf(
                        "reference" to uriString,
                        "displayName" to meta.displayName,
                        "directory" to null,
                        "identity" to identity?.toMap(),
                    )
                },
                closeTarget = { handle -> handle.close() },
                errnoLookup = errnoLookup,
            )
        }
    }

    override fun discardSaveGrant(grant: String, callback: (Result<Unit>) -> Unit) {
        val uriString = saveGrantStore.discard(grant)
        runAsync(callback) {
            if (uriString != null) {
                transport.deleteIfEmpty(uriString)
            }
        }
    }
}
