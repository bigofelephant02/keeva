package tech.taicheng.keelune

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executor
import java.util.concurrent.ExecutorService
import java.util.concurrent.atomic.AtomicBoolean

internal interface FilePort {
    fun pickOpenFile(extensions: List<String>, callback: (Result<Map<String, Any?>?>) -> Unit)
    fun pickSaveFile(suggestedName: String, extensions: List<String>, callback: (Result<Map<String, Any?>?>) -> Unit)
    fun releaseReference(reference: String, callback: (Result<Unit>) -> Unit)
    fun readFile(reference: String, maxBytes: Long, callback: (Result<Map<String, Any?>>) -> Unit)
    fun atomicReplace(reference: String, bytes: ByteArray, callback: (Result<Map<String, Any>?>) -> Unit)
    fun writeNewFile(grant: String, bytes: ByteArray, callback: (Result<Map<String, Any?>>) -> Unit)
    fun discardSaveGrant(grant: String, callback: (Result<Unit>) -> Unit)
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
    private val mutatingExecutor: Executor = SerializingExecutor(executor),
) : FilePort {

    constructor(
        contentResolver: ContentResolver,
        executor: ExecutorService,
        mainHandler: Handler = Handler(Looper.getMainLooper()),
        pickerLauncher: (Intent, (Uri?) -> Unit) -> Unit,
        mutatingExecutor: Executor = SerializingExecutor(executor),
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
        mutatingExecutor = mutatingExecutor,
    )

    private val pickerInFlight = AtomicBoolean(false)

    private fun <T> runAsync(
        callback: (Result<T>) -> Unit,
        writeStarted: Boolean = false,
        mutating: Boolean = false,
        onDispatchFailure: (() -> Unit)? = null,
        work: () -> T,
    ) {
        val targetExecutor = if (mutating) mutatingExecutor else executor
        try {
            targetExecutor.execute {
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
                    val meta = transport.queryMeta(uriString)
                    val displayName = meta.displayName?.trim()?.takeIf { it.isNotEmpty() }
                    val writable = if (meta.writable == false) false else persistedWrite ?: meta.writable
                    mapOf(
                        "reference" to uriString,
                        "displayName" to displayName,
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
                runAsync(callback, mutating = true) {
                    transport.ensureZeroByteTarget(uriString)
                    val (identity, meta) = transport.readIdentityAndMeta(uriString)
                    val displayName = meta.displayName?.trim()?.takeIf { it.isNotEmpty() }
                    val grant = saveGrantStore.register(uriString)
                    mapOf(
                        "token" to grant,
                        "displayName" to displayName,
                        "directory" to null,
                        "destinationIdentity" to identity?.toMap(),
                    )
                }
            },
        )
    }

    override fun releaseReference(reference: String, callback: (Result<Unit>) -> Unit) {
        runAsync(callback, mutating = true) {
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
        runAsync(callback, mutating = true, onDispatchFailure = { bytes.fill(0) }) {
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
        runAsync(callback, mutating = true, onDispatchFailure = { bytes.fill(0) }) {
            SafWriteStateMachine.executeNewWrite(
                bytes = bytes,
                verifyZeroSize = { transport.ensureZeroByteTarget(uriString) },
                openTarget = { transport.openNewWriteHandle(uriString) },
                writeAndSync = { handle, payload -> handle.writeAndSync(payload) },
                finalizeTarget = {
                    transport.takePersistablePermission(uriString, requestWrite = true)
                    val (identity, meta) = transport.readIdentityAndMeta(uriString)
                    val displayName = meta.displayName?.trim()?.takeIf { it.isNotEmpty() }
                    mapOf(
                        "reference" to uriString,
                        "displayName" to displayName,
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
        runAsync(callback, mutating = true) {
            if (uriString != null) {
                transport.deleteIfEmpty(uriString)
            }
        }
    }
}
