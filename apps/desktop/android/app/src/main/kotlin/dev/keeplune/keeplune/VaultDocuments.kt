package dev.keeplune.keeplune

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/** SAF authorization and encrypted byte transport only. No credentials or vault rules. */
class VaultDocuments(private val activity: Activity, channel: MethodChannel) {
    private external fun registerRecoveryRead(host: Long, source: Long, path: String, identity: ByteArray): Long
    private external fun unregisterRecoveryRead(host: Long, registration: Long): Int

    private val worker = Executors.newSingleThreadExecutor()
    private val root = File(activity.cacheDir, "vault-entry").apply { mkdirs() }
    private data class Selection(val file: File, val name: String, val uri: Uri)
    private data class Refresh(val id: String, val previous: Selection)
    private val selections = mutableMapOf<String, Selection>()
    private val retiringSelections = mutableMapOf<String, Selection>()
    private val retiredGrants = mutableSetOf<Uri>()
    // Accessed on the UI thread, like the published selections.
    private val pendingReads = mutableMapOf<Uri, Int>()
    private val preferences = activity.getSharedPreferences("vault-locations", Activity.MODE_PRIVATE)

    private fun referenceUri(reference: String?): Uri = Uri.parse(requireNotNull(reference)).also {
        require(it.scheme == "content" && !it.authority.isNullOrBlank())
    }

    private fun hasReadGrant(uri: Uri) = activity.contentResolver.persistedUriPermissions.any {
        it.uri == uri && it.isReadPermission
    }

    private fun displayName(uri: Uri): String =
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }?.takeIf { it.isNotBlank() } ?: "密码库.kdbx"

    // Decode the old preference for migration. Rust owns the new file index.
    private fun legacyReferences(): List<Map<String, String>> {
        val stored = preferences.getString("recent", null) ?: return emptyList()
        val records = when (val value = JSONTokener(stored).nextValue()) {
            is JSONObject -> listOf(value)
            is JSONArray -> {
                require(value.length() <= 10)
                (0 until value.length()).map { value.getJSONObject(it) }
            }
            else -> throw IllegalArgumentException()
        }
        return records.map { item ->
            val uri = referenceUri(item.getString("uri"))
            val filename = try { displayName(uri) } catch (_: Exception) { "密码库.kdbx" }
            mapOf("reference" to uri.toString(), "filename" to filename)
        }
    }

    private fun releaseRetiredGrant(uri: Uri): Boolean = try {
        if (uri in retiredGrants && uri !in pendingReads && selections.values.none { it.uri == uri }) {
            if (hasReadGrant(uri)) {
                activity.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            retiredGrants.remove(uri)
        }
        uri !in retiredGrants
    } catch (_: Exception) {
        false
    }

    private fun finishRead(uri: Uri) {
        val count = pendingReads.getValue(uri)
        if (count == 1) pendingReads.remove(uri)
        else pendingReads[uri] = count - 1
    }

    private fun releaseSelection(id: String): Boolean {
        // Retire access immediately. Keep the exact cleanup target if a later
        // attempt needs to finish deleting staging or releasing the grant.
        val selected = selections.remove(id)?.also { retiringSelections[id] = it }
            ?: retiringSelections[id] ?: return false
        val deleted = try {
            selected.file.parentFile?.deleteRecursively() == true
        } catch (_: Exception) {
            false
        }
        releaseRetiredGrant(selected.uri)
        check(deleted)
        retiringSelections.remove(id)
        return true
    }
    private data class Pick(val result: MethodChannel.Result, val maximumBytes: Long)
    private class DocumentTooLarge : Exception()
    private var pending: Pick? = null

    private fun maximumBytes(call: MethodCall): Long =
        requireNotNull(call.argument<Number>("maximumBytes")).toLong().also { require(it > 0) }
    init {
        // Only encrypted process-local staging; never document-provider files.
        root.listFiles()?.forEach { it.deleteRecursively() }
        channel.setMethodCallHandler(::call)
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
            val identity = MessageDigest.getInstance("SHA-256")
                .digest(selection.uri.toString().toByteArray(Charsets.UTF_8))
            System.loadLibrary("keeplune_android_bridge")
            val registration = registerRecoveryRead(host, source, directory.path, identity)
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
        when (unregisterRecoveryRead(host, registration)) {
            0 -> result.success(true)
            2 -> result.success(false) // Rust has already revoked this registration.
            -1 -> result.notImplemented()
            else -> result.error("file_access", "无法撤销密码库恢复目录授权。", null)
        }
    }

    private fun call(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "prepareDocumentRecoveryReadScope" -> prepareRecoveryRead(call, result)
            "closeDocumentRecoveryReadScope" -> closeRecoveryRead(call, result)
            "choose" -> {
                if (pending != null) { fail(result, "busy"); return }
                try {
                    pending = Pick(result, maximumBytes(call))
                    activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    }, 4701)
                } catch (_: Exception) { pending = null; fail(result) }
            }
            "legacyFileReferences" -> worker.execute {
                try {
                    val entries = legacyReferences()
                    activity.runOnUiThread { result.success(entries) }
                } catch (_: Exception) {
                    activity.runOnUiThread { result.error("recent_history", "暂时无法读取以前打开的密码库。", null) }
                }
            }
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
                if (!hasReadGrant(uri)) {
                    activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                check(hasReadGrant(uri))
                retiredGrants.remove(uri)
                result.success(mapOf("reference" to uri.toString(), "filename" to selection.name, "readOnly" to true))
            } catch (_: Exception) { result.error("recent_history", "未能记住本次打开的密码库。", null) }
            "releaseFileReference" -> try {
                val uri = referenceUri(call.argument<String>("reference"))
                retiredGrants.add(uri)
                result.success(releaseRetiredGrant(uri))
            } catch (_: Exception) { result.success(false) }
            "reopenFileReference" -> try {
                val uri = referenceUri(call.argument<String>("reference"))
                if (hasReadGrant(uri)) readDocument(uri, result, maximumBytes(call)) else fail(result)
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
        if (request != 4701) return false
        val chosen = pending ?: return true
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
    private fun readDocument(uri: Uri, result: MethodChannel.Result, maximumBytes: Long, refresh: Refresh? = null) {
        pendingReads[uri] = pendingReads.getOrDefault(uri, 0) + 1
        worker.execute {
            var temporary: File? = null
            try {
                val resolver = activity.contentResolver
                val name = displayName(uri)
                val stagingId = UUID.randomUUID().toString()
                val dir = File(root, stagingId).apply { check(mkdir()) }; temporary = dir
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
                    finishRead(uri)
                    val id = refresh?.id ?: stagingId
                    if (refresh != null && selections[id] !== refresh.previous) {
                        // A release or another refresh won while copying the encrypted file.
                        dir.deleteRecursively()
                        releaseRetiredGrant(uri)
                        fail(result)
                    } else {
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
                    finishRead(uri)
                    releaseRetiredGrant(uri)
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
