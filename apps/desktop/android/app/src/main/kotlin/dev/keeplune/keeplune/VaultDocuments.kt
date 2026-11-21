package dev.keeplune.keeplune

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
/** SAF authorization and encrypted byte transport only. No credentials or vault rules. */
class VaultDocuments(private val activity: Activity, private val channel: MethodChannel) {
    private external fun registerRecoveryRead(host: Long, source: Long, path: String, locator: ByteArray): Long
    private external fun unregisterRecoveryRead(host: Long, registration: Long): Int

    private val worker = Executors.newSingleThreadExecutor()
    private val staging = lazy { openStaging(activity.cacheDir) }
    @Volatile private var closed = false
    private data class Selection(val file: File, val name: String, val uri: Uri)
    private data class Refresh(val id: String, val previous: Selection)
    private val selections = mutableMapOf<String, Selection>()
    private val retiringSelections = mutableMapOf<String, Selection>()
    private val preferences = activity.getSharedPreferences("vault-locations", Activity.MODE_PRIVATE)

    private companion object {
        private var preparedStaging = false
        private var nextPickerRequest = 4701
        // Persisted SAF grants are shared by the application. Count active
        // selections and reads across adapters on the Activity thread.
        private val activeUriUses = mutableMapOf<Uri, Int>()
        private val releasingUris = mutableSetOf<Uri>()
        private val releaseWorker = Executors.newCachedThreadPool()
        private val main = Handler(Looper.getMainLooper())

        fun borrowUri(uri: Uri): Boolean {
            if (uri in releasingUris) return false
            activeUriUses[uri] = activeUriUses.getOrDefault(uri, 0) + 1
            return true
        }

        fun returnUri(uri: Uri) {
            val count = activeUriUses.getValue(uri)
            if (count == 1) activeUriUses.remove(uri) else activeUriUses[uri] = count - 1
        }

        fun hasReadGrant(resolver: ContentResolver, uri: Uri) =
            resolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission }

        fun releaseGrant(resolver: ContentResolver, uri: Uri, result: MethodChannel.Result) {
            if (uri in activeUriUses || !releasingUris.add(uri)) {
                result.success(false)
                return
            }
            try {
                releaseWorker.execute {
                    val confirmed = try {
                        if (hasReadGrant(resolver, uri)) {
                            resolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        !hasReadGrant(resolver, uri)
                    } catch (_: Exception) {
                        false
                    }
                    main.post {
                        releasingUris.remove(uri)
                        result.success(confirmed)
                    }
                }
            } catch (_: RejectedExecutionException) {
                releasingUris.remove(uri)
                result.success(false)
            }
        }

        // Activity callbacks run on the main thread. A replacement adapter
        // must never reuse the code of a picker launched by an old adapter.
        fun pickerRequest(): Int {
            check(nextPickerRequest <= 0xFFFF)
            return nextPickerRequest++
        }

        @Synchronized
        fun openStaging(cache: File): File {
            val root = File(cache, "vault-entry")
            check(root.isDirectory || root.mkdirs())
            if (!preparedStaging) {
                // Once per application process, before any adapter owns staging.
                root.listFiles()?.forEach { it.deleteRecursively() }
                preparedStaging = true
            }
            return Files.createTempDirectory(root.toPath(), "owner-").toFile()
        }
    }

    private fun referenceUri(reference: String?): Uri = Uri.parse(requireNotNull(reference)).also {
        require(it.scheme == "content" && !it.authority.isNullOrBlank())
    }

    private fun hasReadGrant(uri: Uri) = hasReadGrant(activity.contentResolver, uri)

    private fun displayName(uri: Uri): String =
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }?.takeIf { it.isNotBlank() } ?: "密码库.kdbx"

    private fun legacyValue(result: MethodChannel.Result, uri: Uri? = null, read: () -> Any?) {
        if (uri != null && !borrowUri(uri)) {
            result.error("recent_history", "暂时无法读取以前打开的密码库。", null)
            return
        }
        worker.execute {
            try {
                val value = read()
                activity.runOnUiThread {
                    if (uri != null) returnUri(uri)
                    if (closed) fail(result, "stale") else result.success(value)
                }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    if (uri != null) returnUri(uri)
                    if (closed) fail(result, "stale")
                    else result.error("recent_history", "暂时无法读取以前打开的密码库。", null)
                }
            }
        }
    }

    private fun releaseSelection(id: String): Boolean {
        // Retire access immediately. Keep the exact cleanup target if a later
        // attempt needs to finish deleting staging.
        val selected = selections.remove(id)?.also {
            returnUri(it.uri)
            retiringSelections[id] = it
        }
            ?: retiringSelections[id] ?: return false
        val deleted = try {
            selected.file.parentFile?.deleteRecursively() == true
        } catch (_: Exception) {
            false
        }
        check(deleted)
        retiringSelections.remove(id)
        return true
    }
    private data class Pick(val result: MethodChannel.Result, val maximumBytes: Long, val request: Int)
    private class DocumentTooLarge : Exception()
    private var pending: Pick? = null

    private fun maximumBytes(call: MethodCall): Long =
        requireNotNull(call.argument<Number>("maximumBytes")).toLong().also { require(it > 0) }
    init {
        channel.setMethodCallHandler(::call)
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        val pick = pending
        pending = null
        if (pick != null) fail(pick.result, "stale")
        selections.values.forEach { returnUri(it.uri) }
        selections.clear()
        // Runs after every queued read and only removes this adapter's staging.
        worker.execute { if (staging.isInitialized()) staging.value.deleteRecursively() }
        worker.shutdown()
    }

    private fun fail(result: MethodChannel.Result, code: String = "file_access") {
        result.error(code, "无法访问文件，请重新选择", mapOf("canReselect" to true))
    }
    private fun transport(id: String, s: Selection) = mapOf("id" to id, "name" to s.name, "path" to s.file.path)

    private fun prepareRecoveryRead(call: MethodCall, result: MethodChannel.Result) {
        val host = call.argument<Number>("host")?.toLong()
        val source = call.argument<Number>("source")?.toLong()
        val selection = selections[call.argument<String>("id")]
        if (host == null || host <= 0 || source == null || source <= 0 || selection == null) {
            result.error("file_access", "密码库文件授权已失效。", null)
            return
        }
        val directory = File(activity.filesDir, "vault-recovery")
        try {
            try {
                Os.mkdir(directory.path, 448) // 0700
            } catch (error: ErrnoException) {
                if (error.errno != OsConstants.EEXIST) throw error
            }
            val locator = selection.uri.toString().toByteArray(Charsets.UTF_8)
            System.loadLibrary("keeplune_android_bridge")
            val registration = registerRecoveryRead(host, source, directory.path, locator)
            when {
                registration > 0 -> result.success(registration)
                registration < 0 -> result.notImplemented()
                else -> result.error("file_access", "无法取得密码库恢复目录授权。", null)
            }
        } catch (_: UnsatisfiedLinkError) {
            result.notImplemented()
        } catch (_: Exception) {
            result.error("file_access", "无法取得密码库恢复目录授权。", null)
        }
    }

    private fun closeRecoveryRead(call: MethodCall, result: MethodChannel.Result) {
        val host = call.argument<Number>("host")?.toLong()
        val registration = call.argument<Number>("registration")?.toLong()
        if (host == null || host <= 0 || registration == null || registration <= 0) {
            result.error("file_access", "无法撤销密码库恢复目录授权。", null)
            return
        }
        val status = try {
            unregisterRecoveryRead(host, registration)
        } catch (_: UnsatisfiedLinkError) {
            result.notImplemented()
            return
        }
        when (status) {
            0 -> result.success(true)
            2 -> result.success(false) // Rust has already revoked this registration.
            -1 -> result.notImplemented()
            else -> result.error("file_access", "无法撤销密码库恢复目录授权。", null)
        }
    }

    private fun call(call: MethodCall, result: MethodChannel.Result) {
        if (closed) {
            fail(result, "stale")
            return
        }
        when (call.method) {
            "prepareDocumentRecoveryReadScope" -> prepareRecoveryRead(call, result)
            "closeDocumentRecoveryReadScope" -> closeRecoveryRead(call, result)
            "choose" -> {
                if (pending != null) { fail(result, "busy"); return }
                try {
                    val request = pickerRequest()
                    pending = Pick(result, maximumBytes(call), request)
                    activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    }, request)
                } catch (_: Exception) { pending = null; fail(result) }
            }
            "readLegacyFileReferences" -> legacyValue(result) { preferences.getString("recent", null) }
            "describeFileReference" -> try {
                val uri = referenceUri(call.argument<String>("reference"))
                legacyValue(result, uri) {
                    val name = try { displayName(uri) } catch (_: Exception) { "密码库.kdbx" }
                    mapOf("reference" to uri.toString(), "filename" to name, "readOnly" to true)
                }
            } catch (_: Exception) { result.error("recent_history", "暂时无法读取以前打开的密码库。", null) }
            "identifyFileReference" -> {
                val selection = selections[call.argument<String>("id")]
                if (selection == null) {
                    result.error("recent_history", "无法确认所选文件的引用。", null)
                } else {
                    result.success(selection.uri.toString())
                }
            }
            "retainFileReference" -> try {
                val selection = selections[call.argument<String>("id")] ?: throw IllegalArgumentException()
                val uri = selection.uri
                val reference = uri.toString()
                require(reference == call.argument<String>("reference"))
                if (!hasReadGrant(uri)) {
                    activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                check(hasReadGrant(uri))
                result.success(mapOf("reference" to reference, "filename" to selection.name, "readOnly" to true))
            } catch (_: Exception) { result.error("recent_history", "未能记住本次打开的密码库。", null) }
            "releaseFileReference" -> try {
                releaseGrant(activity.applicationContext.contentResolver,
                    referenceUri(call.argument<String>("reference")), result)
            } catch (_: Exception) { result.success(false) }
            "reopenFileReference" -> try {
                val uri = referenceUri(call.argument<String>("reference"))
                readDocument(uri, result, maximumBytes(call), requiresPersistedGrant = true)
            } catch (_: Exception) { fail(result) }
            "refresh" -> try {
                val id = call.argument<String>("id")
                val previous = selections[id]
                if (id == null || previous == null) fail(result)
                else readDocument(previous.uri, result, maximumBytes(call), Refresh(id, previous))
            } catch (_: Exception) { fail(result) }
            "release" -> {
                val id = call.argument<String>("id")
                if (id == null || id.isEmpty()) {
                    fail(result, "invalid")
                } else {
                    try {
                        result.success(releaseSelection(id))
                    } catch (_: Exception) {
                        result.error("file_access", "无法完成旧文件授权的清理。", null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }
    fun onResult(request: Int, code: Int, data: Intent?): Boolean {
        val chosen = pending ?: return false
        if (request != chosen.request) return false
        pending = null
        val result = chosen.result
        val uri = data?.data
        if (code == Activity.RESULT_CANCELED) { result.success(null); return true }
        if (code != Activity.RESULT_OK || uri == null ||
            uri.scheme != "content" || uri.authority.isNullOrBlank()) {
            fail(result); return true
        }
        readDocument(uri, result, chosen.maximumBytes)
        return true
    }
    private fun readDocument(uri: Uri, result: MethodChannel.Result, maximumBytes: Long,
                             refresh: Refresh? = null, requiresPersistedGrant: Boolean = false) {
        if (!borrowUri(uri)) {
            fail(result, "busy")
            return
        }
        worker.execute {
            var temporary: File? = null
            try {
                if (closed) {
                    activity.runOnUiThread {
                        returnUri(uri)
                        fail(result, "stale")
                    }
                    return@execute
                }
                val resolver = activity.contentResolver
                if (requiresPersistedGrant && !hasReadGrant(resolver, uri)) throw IllegalStateException()
                val name = displayName(uri)
                val stagingId = UUID.randomUUID().toString()
                val dir = File(staging.value, stagingId).apply { check(mkdir()) }; temporary = dir
                val file = File(dir, "vault.kdbx")
                resolver.openInputStream(uri)?.use { input -> file.outputStream().use { output ->
                    val buffer = ByteArray(65536)
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (count > maximumBytes - total) throw DocumentTooLarge()
                        output.write(buffer, 0, count)
                        total += count
                    }
                } } ?: throw IllegalStateException()
                val selected = Selection(file, name, uri)
                activity.runOnUiThread {
                    val id = refresh?.id ?: stagingId
                    if (closed) {
                        returnUri(uri)
                        fail(result, "stale")
                    } else if (refresh != null && selections[id] !== refresh.previous) {
                        // A release or another refresh won while copying the encrypted file.
                        returnUri(uri)
                        dir.deleteRecursively()
                        fail(result)
                    } else {
                        // A refreshed selection already holds its own borrow.
                        if (refresh != null) returnUri(uri)
                        selections[id] = selected
                        // Rust owns its admitted snapshot. Each refresh uses a fresh staging
                        // path so it never overwrites a file another read has already opened.
                        refresh?.previous?.file?.parentFile?.deleteRecursively()
                        result.success(transport(id, selected))
                    }
                }
                temporary = null
            } catch (error: Exception) {
                temporary?.deleteRecursively()
                activity.runOnUiThread {
                    returnUri(uri)
                    if (closed) {
                        fail(result, "stale")
                        return@runOnUiThread
                    }
                    if (error is DocumentTooLarge) {
                        result.error("file_access", "所选密码库超过可处理的大小。",
                            mapOf("canReselect" to false, "fileReason" to "resourceLimit"))
                    } else {
                        fail(result)
                    }
                }
            }
        }
    }
}
