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
    private val pendingStartupGrantReleases = mutableSetOf<Uri>()
    // Accessed on the UI thread, like the published selections.
    private val pendingReads = mutableMapOf<Uri, Int>()
    private val preferences = activity.getSharedPreferences("vault-locations", Activity.MODE_PRIVATE)
    private data class StartupLocation(val id: String, val uri: Uri)

    private fun startupLocation(item: JSONObject): StartupLocation {
        val id = item.get("id") as? String ?: throw IllegalArgumentException()
        val locator = item.get("uri") as? String ?: throw IllegalArgumentException()
        val uri = Uri.parse(locator)
        require(id.isNotBlank() && uri.scheme == "content" && !uri.authority.isNullOrBlank())
        return StartupLocation(id, uri)
    }

    private fun startupLocations(): List<StartupLocation> {
        val stored = preferences.getString("recent", null) ?: return emptyList()
        return when (val value = JSONTokener(stored).nextValue()) {
            is JSONObject -> listOf(startupLocation(value))
            // Older versions retained a list of read grants. Read it so the
            // next successful selection can release the superseded grants.
            is JSONArray -> {
                require(value.length() <= 10)
                (0 until value.length()).map { startupLocation(value.getJSONObject(it)) }
            }
            else -> throw IllegalArgumentException()
        }
    }

    private fun store(item: StartupLocation) {
        val value = JSONObject().put("id", item.id).put("uri", item.uri.toString())
        check(preferences.edit().putString("recent", value.toString()).commit())
    }
    private fun releaseUnrecordedGrant(uri: Uri): Boolean = try {
        if (uri !in pendingReads &&
            selections.values.none { it.uri == uri } &&
            startupLocations().none { it.uri == uri }) {
            val resolver = activity.contentResolver
            if (resolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission }) {
                resolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        }
        true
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
        val grantReleased = releaseUnrecordedGrant(selected.uri)
        check(deleted && grantReleased)
        retiringSelections.remove(id)
        return true
    }
    private var pending: MethodChannel.Result? = null
    init {
        // Only encrypted process-local staging; never document-provider files.
        root.listFiles()?.forEach { it.deleteRecursively() }
        channel.setMethodCallHandler(::call)
    }
    private fun fail(result: MethodChannel.Result, code: String = "file_access") {
        result.error(code, "无法访问文件，请重新选择", null)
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
                pending = result
                try {
                    activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    }, 4701)
                } catch (_: Exception) { pending = null; fail(result) }
            }
            "lastOpened" -> try {
                result.success(startupLocations().firstOrNull()?.id)
            } catch (_: Exception) { result.error("startup_location", "暂时无法读取上次打开的位置", null) }
            "remember" -> try {
                val selected = selections[call.argument<String>("id")] ?: throw IllegalArgumentException()
                val uri = selected.uri
                check(activity.contentResolver.persistedUriPermissions.any {
                    it.uri == uri && it.isReadPermission
                })
                val old = startupLocations()
                val record = StartupLocation(old.firstOrNull { it.uri == uri }?.id ?: UUID.randomUUID().toString(), uri)
                store(record)
                pendingStartupGrantReleases.addAll(old.map { it.uri }.filter { it != uri })
                pendingStartupGrantReleases.remove(uri)
                pendingStartupGrantReleases.removeAll { releaseUnrecordedGrant(it) }
                if (pendingStartupGrantReleases.isEmpty()) {
                    result.success(true)
                } else {
                    result.error("startup_grant_cleanup", "已记住当前密码库，但暂时无法释放旧文件授权。", null)
                }
            } catch (_: Exception) { result.error("startup_location", "未能记住本次打开的密码库", null) }
            "reopen" -> try {
                val item = startupLocations().firstOrNull()?.takeIf { it.id == call.argument<String>("id") } ?: throw IllegalArgumentException()
                readDocument(item.uri, result)
            } catch (_: Exception) { fail(result) }
            "refresh" -> {
                val id = call.argument<String>("id")
                val previous = selections[id]
                if (id == null || previous == null) fail(result)
                else readDocument(previous.uri, result, Refresh(id, previous))
            }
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
        val result = pending ?: return true
        pending = null
        val uri = data?.data
        if (code == Activity.RESULT_CANCELED) { result.success(null); return true }
        if (code != Activity.RESULT_OK || uri == null ||
            uri.scheme != "content" || uri.authority.isNullOrBlank()) {
            fail(result); return true
        }
        try {
            val flags = data?.flags ?: 0
            val required = Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION
            if ((flags and required) == required) {
                activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        } catch (_: Exception) {
            // A temporary grant can still open the selected document now.
        }
        readDocument(uri, result)
        return true
    }
    private fun readDocument(uri: Uri, result: MethodChannel.Result, refresh: Refresh? = null) {
        pendingReads[uri] = pendingReads.getOrDefault(uri, 0) + 1
        worker.execute {
            var temporary: File? = null
            try {
                val resolver = activity.contentResolver
                val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                }?.takeIf { it.isNotBlank() } ?: "密码库.kdbx"
                val stagingId = UUID.randomUUID().toString()
                val dir = File(root, stagingId).apply { check(mkdir()) }; temporary = dir
                val file = File(dir, "vault.kdbx")
                resolver.openInputStream(uri)?.use { input -> file.outputStream().use { output ->
                    val buffer = ByteArray(65536); var total = 0
                    while (true) { val n = input.read(buffer); if (n < 0) break; total += n; require(total <= 32 * 1024 * 1024); output.write(buffer, 0, n) }
                } } ?: throw IllegalStateException()
                val selected = Selection(file, name, uri)
                activity.runOnUiThread {
                    finishRead(uri)
                    val id = refresh?.id ?: stagingId
                    if (refresh != null && selections[id] !== refresh.previous) {
                        // A release or another refresh won while copying the encrypted file.
                        dir.deleteRecursively()
                        releaseUnrecordedGrant(uri)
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
            } catch (_: Exception) {
                temporary?.deleteRecursively()
                activity.runOnUiThread {
                    finishRead(uri)
                    releaseUnrecordedGrant(uri)
                    result.error("file_access", "文件访问已失效，请重新选择密码库。", null)
                }
            }
        }
    }
}
