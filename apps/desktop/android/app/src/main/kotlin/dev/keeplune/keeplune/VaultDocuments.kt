package dev.keeplune.keeplune

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.security.MessageDigest
import org.json.JSONArray
import org.json.JSONObject

/** SAF authorization and encrypted byte transport only. No credentials or vault rules. */
class VaultDocuments(private val activity: Activity, channel: MethodChannel) {
    private val worker = Executors.newSingleThreadExecutor()
    private val root = File(activity.cacheDir, "vault-entry").apply { mkdirs() }
    private data class Selection(val file: File, val name: String, val uri: Uri?) {
        val revoked = AtomicBoolean()
    }
    private val selections = mutableMapOf<String, Selection>()
    private val preferences = activity.getSharedPreferences("vault-locations", Activity.MODE_PRIVATE)
    private data class Recent(val id: String, val name: String, val uri: Uri)
    private fun history(): List<Recent> {
        val array = JSONArray(preferences.getString("recent", "[]"))
        require(array.length() <= 10)
        return (0 until array.length()).map { i ->
            val item = array.getJSONObject(i)
            Recent(item.getString("id"), item.getString("name"), Uri.parse(item.getString("uri")))
        }
    }
    private fun store(items: List<Recent>) {
        val array = JSONArray()
        items.forEach { array.put(JSONObject().put("id", it.id).put("name", it.name).put("uri", it.uri.toString())) }
        check(preferences.edit().putString("recent", array.toString()).commit())
    }
    private fun releaseGrant(uri: Uri) {
        try { activity.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Exception) { }
    }
    private fun releaseUnrecordedGrant(uri: Uri) {
        try { if (selections.values.none { it.uri == uri } && history().none { it.uri == uri }) releaseGrant(uri) } catch (_: Exception) { }
    }
    private var pending: MethodChannel.Result? = null
    private var exporting: Selection? = null
    private var exportingId: String? = null
    init {
        // Only encrypted process-local staging; never document-provider files.
        root.listFiles()?.forEach { it.deleteRecursively() }
        channel.setMethodCallHandler(::call)
    }
    private fun fail(result: MethodChannel.Result, code: String = "file_access") {
        result.error(code, "无法访问文件，请重新选择", null)
    }
    private fun transport(id: String, s: Selection) = mapOf("id" to id, "name" to s.name, "path" to s.file.path)
    private fun call(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "choose" -> {
                if (pending != null) { fail(result, "busy"); return }
                pending = result
                try {
                    activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    }, 4701)
                } catch (_: Exception) { pending = null; fail(result) }
            }
            "stage" -> {
                val id = UUID.randomUUID().toString()
                val dir = File(root, id)
                if (!dir.mkdir()) { fail(result); return }
                val s = Selection(File(dir, "vault.kdbx"), "", null)
                selections[id] = s
                result.success(mapOf("id" to id, "directory" to dir.path))
            }
            "publish" -> {
                val id = call.argument<String>("id")
                val s = selections[id]
                val name = call.argument<String>("name")
                if (pending != null || s == null || s.uri != null || !s.file.isFile || name.isNullOrBlank()) { fail(result); return }
                pending = result; exporting = s; exportingId = id
                try {
                    activity.startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, name.replace(Regex("[/\\\\\\p{Cntrl}]"), "_").take(160).let { if (it.endsWith(".kdbx", true)) it else "$it.kdbx" })
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    }, 4702)
                } catch (_: Exception) { pending = null; exporting = null; exportingId = null; fail(result) }
            }
            "recent" -> try {
                result.success(history().map { mapOf("id" to it.id, "name" to it.name) })
            } catch (_: Exception) { result.error("recent", "暂时无法读取最近记录", null) }
            "remember" -> try {
                val selected = selections[call.argument<String>("id")] ?: throw IllegalArgumentException()
                val uri = selected.uri ?: throw IllegalArgumentException()
                check(activity.contentResolver.persistedUriPermissions.any {
                    it.uri == uri && it.isReadPermission
                })
                val old = history()
                val record = Recent(old.firstOrNull { it.uri == uri }?.id ?: UUID.randomUUID().toString(), selected.name, uri)
                val updated = (listOf(record) + old.filter { it.uri != uri }).take(10)
                store(updated)
                old.filter { entry -> updated.none { it.uri == entry.uri } }.forEach { releaseUnrecordedGrant(it.uri) }
                result.success(mapOf("id" to record.id))
            } catch (_: Exception) { result.error("recent", "未能保存最近记录", null) }
            "forget" -> try {
                val id = call.argument<String>("id") ?: throw IllegalArgumentException()
                val old = history()
                store(old.filter { it.id != id })
                old.filter { it.id == id }.forEach { releaseUnrecordedGrant(it.uri) }
                result.success(null)
            } catch (_: Exception) { result.error("recent", "未能移除记录，请重试", null) }
            "clearRecent" -> try {
                val old = history()
                store(emptyList())
                old.forEach { releaseUnrecordedGrant(it.uri) }
                result.success(null)
            } catch (_: Exception) { result.error("recent", "未能清除最近记录，请重试", null) }
            "reopen" -> try {
                val item = history().firstOrNull { it.id == call.argument<String>("id") } ?: throw IllegalArgumentException()
                readDocument(item.uri, result)
            } catch (_: Exception) { fail(result) }
            "refresh" -> {
                val uri = selections[call.argument<String>("id")]?.uri
                if (uri == null) fail(result) else readDocument(uri, result)
            }
            "release" -> {
                val selected = selections.remove(call.argument<String>("id"))
                selected?.revoked?.set(true)
                selected?.file?.parentFile?.deleteRecursively()
                selected?.uri?.let { releaseUnrecordedGrant(it) }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
    fun onResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != 4701 && request != 4702) return false
        val result = pending ?: return true
        pending = null
        val staged = exporting; val stagedId = exportingId
        exporting = null; exportingId = null
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null ||
            (request == 4702 && (staged == null || staged.revoked.get()))
        ) { result.success(null); return true }
        try {
            val flags = data?.flags ?: 0
            val required = Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION
            if ((flags and required) == required) {
                activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        } catch (_: Exception) {
            // A temporary grant can still open the selected document now.
        }
        if (request == 4701) {
            readDocument(uri, result)
            return true
        }
        worker.execute {
            try {
                val resolver = activity.contentResolver
                val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                } ?: "密码库.kdbx"
                require(staged != null && stagedId != null && !staged.revoked.get())
                // ACTION_CREATE_DOCUMENT creates a new document; never expose an overwrite operation.
                resolver.openInputStream(uri)?.use { require(it.read() == -1) }
                    ?: throw IllegalStateException()
                staged.file.inputStream().use { input ->
                    require(!staged.revoked.get())
                    resolver.openOutputStream(uri, "w")?.use { output ->
                        input.copyTo(output)
                        output.flush()
                    } ?: throw IllegalStateException()
                }
                val expected = staged.file.inputStream().use { hash(it) }
                val actual = resolver.openInputStream(uri)?.use { hash(it) } ?: throw IllegalStateException()
                require(MessageDigest.isEqual(expected, actual))
                val selected = Selection(staged.file, name, uri)
                activity.runOnUiThread {
                    if (staged.revoked.get() || selections[stagedId] !== staged) {
                        releaseUnrecordedGrant(uri)
                        result.success(null)
                    } else {
                        selections[stagedId] = selected
                        result.success(transport(stagedId, selected))
                    }
                }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    releaseUnrecordedGrant(uri)
                    result.error("publication_uncertain", "未能确认文件保存成功，请检查所选位置后再试", null)
                }
            }
        }
        return true
    }
    private fun readDocument(uri: Uri, result: MethodChannel.Result) {
        worker.execute {
            var temporary: File? = null
            try {
                val resolver = activity.contentResolver
                val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                } ?: "密码库.kdbx"
                val id = UUID.randomUUID().toString()
                val dir = File(root, id).apply { check(mkdir()) }; temporary = dir
                val file = File(dir, "vault.kdbx")
                resolver.openInputStream(uri)?.use { input -> file.outputStream().use { output ->
                    val buffer = ByteArray(65536); var total = 0
                    while (true) { val n = input.read(buffer); if (n < 0) break; total += n; require(total <= 32 * 1024 * 1024); output.write(buffer, 0, n) }
                } } ?: throw IllegalStateException()
                val selected = Selection(file, name, uri)
                activity.runOnUiThread { selections[id] = selected; result.success(transport(id, selected)) }
                temporary = null
            } catch (_: Exception) {
                temporary?.deleteRecursively()
                activity.runOnUiThread { releaseUnrecordedGrant(uri); result.error("file_access", "文件访问已失效，请重新选择密码库。", null) }
            }
        }
    }
    private fun hash(input: java.io.InputStream): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(65536); var total = 0
        while (true) { val n = input.read(buffer); if (n < 0) break; total += n; require(total <= 32 * 1024 * 1024); digest.update(buffer, 0, n) }
        return digest.digest()
    }
}
