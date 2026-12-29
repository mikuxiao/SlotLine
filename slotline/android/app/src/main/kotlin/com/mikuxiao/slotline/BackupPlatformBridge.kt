package com.mikuxiao.slotline

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.KeyStore
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.RejectedExecutionException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 零存储危险权限的原生数据管理桥接（SAF 文件/目录持久化授权 + FileProvider 分享 + Android Keystore 安全存储）。
 * 所有大文件载荷均通过应用私有临时文件路径传递，避开 Android Binder 1MB 传输上限。
 */
class BackupPlatformBridge(
    private val activity: Activity,
    private val ioExecutor: ExecutorService,
) {
    companion object {
        const val CHANNEL_NAME = "slotline/backup_platform"
        private const val REQ_CREATE_DOC = 9201
        private const val REQ_OPEN_DOC = 9202
        private const val REQ_OPEN_TREE = 9203

        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "slotline_backup_keystore_v1"
        private const val SECURE_PREFS_NAME = "slotline_secure_vault"
        private const val GCM_IV_LEN = 12
        private const val GCM_TAG_BITS = 128
    }

    private var pendingCreateResult: MethodChannel.Result? = null
    private var pendingCreateSourcePath: String? = null
    private var pendingOpenResult: MethodChannel.Result? = null
    private var pendingTreeResult: MethodChannel.Result? = null

    fun connect(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler(::handleCall)
    }

    fun disconnect(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler(null)
        pendingCreateResult = null
        pendingCreateSourcePath = null
        pendingOpenResult = null
        pendingTreeResult = null
    }

    private fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDeviceInfo" -> {
                val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
                val model = Build.MODEL?.trim().orEmpty()
                val label = when {
                    manufacturer.isEmpty() -> model.ifEmpty { "Android" }
                    model.startsWith(manufacturer, ignoreCase = true) -> model
                    else -> "$manufacturer $model".trim()
                }
                result.success(
                    mapOf(
                        "platform" to "android",
                        "label" to label,
                        "filesDir" to activity.filesDir.absolutePath,
                        "cacheDir" to activity.cacheDir.absolutePath,
                    )
                )
            }

            "createDocument" -> {
                if (pendingCreateResult != null) {
                    result.error("BUSY", "另一个保存对话框正在进行", null)
                    return
                }
                val fileName = (call.argument<String>("fileName") ?: "slotline-backup.slotline.zip").trim()
                val mimeType = (call.argument<String>("mimeType") ?: "application/octet-stream").trim()
                val sourceFilePath = call.argument<String>("sourceFilePath")
                if (sourceFilePath.isNullOrBlank() || !File(sourceFilePath).exists()) {
                    result.error("INVALID_SOURCE", "待导出源文件不存在", null)
                    return
                }
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = mimeType
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                pendingCreateResult = result
                pendingCreateSourcePath = sourceFilePath
                try {
                    activity.startActivityForResult(intent, REQ_CREATE_DOC)
                } catch (e: Exception) {
                    pendingCreateResult = null
                    pendingCreateSourcePath = null
                    result.error("LAUNCH_FAILED", e.message, null)
                }
            }

            "openDocument" -> {
                if (pendingOpenResult != null) {
                    result.error("BUSY", "另一个文件选择器正在进行", null)
                    return
                }
                val mimeTypes = call.argument<List<String>>("mimeTypes")
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    if (!mimeTypes.isNullOrEmpty()) {
                        putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
                    }
                }
                pendingOpenResult = result
                try {
                    activity.startActivityForResult(intent, REQ_OPEN_DOC)
                } catch (e: Exception) {
                    pendingOpenResult = null
                    result.error("LAUNCH_FAILED", e.message, null)
                }
            }

            "shareFile" -> {
                val sourceFilePath = call.argument<String>("sourceFilePath")
                val fileName = sanitizeFileName(call.argument<String>("fileName") ?: "slotline-backup.slotline.zip")
                val mimeType = (call.argument<String>("mimeType") ?: "application/octet-stream").trim()
                val subject = call.argument<String>("subject") ?: fileName
                if (sourceFilePath.isNullOrBlank() || !File(sourceFilePath).exists()) {
                    result.error("INVALID_SOURCE", "待分享文件不存在", null)
                    return
                }
                runIo(result) {
                    val shareDir = File(activity.cacheDir, "shared_exports").apply { mkdirs() }
                    val staged = File(shareDir, fileName)
                    FileInputStream(File(sourceFilePath)).use { input ->
                        FileOutputStream(staged).use { output ->
                            input.copyTo(output, bufferSize = 64 * 1024)
                        }
                    }
                    val uri = FileProvider.getUriForFile(
                        activity,
                        "${activity.packageName}.fileprovider",
                        staged,
                    )
                    activity.runOnUiThread {
                        if (activity.isDestroyed || activity.isFinishing) return@runOnUiThread
                        try {
                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                type = mimeType
                                putExtra(Intent.EXTRA_STREAM, uri)
                                putExtra(Intent.EXTRA_SUBJECT, subject)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            activity.startActivity(Intent.createChooser(sendIntent, "分享备份文件"))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message, null)
                        }
                    }
                }
            }

            "pickSafTree" -> {
                if (pendingTreeResult != null) {
                    result.error("BUSY", "目录选择器正在进行", null)
                    return
                }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                    )
                }
                pendingTreeResult = result
                try {
                    activity.startActivityForResult(intent, REQ_OPEN_TREE)
                } catch (e: Exception) {
                    pendingTreeResult = null
                    result.error("LAUNCH_FAILED", e.message, null)
                }
            }

            "releaseSafTree" -> {
                val treeUriStr = call.argument<String>("treeUri")
                if (!treeUriStr.isNullOrBlank()) {
                    try {
                        activity.contentResolver.releasePersistableUriPermission(
                            Uri.parse(treeUriStr),
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                        )
                    } catch (_: Exception) {
                        // 已失效或未授权时静默忽略
                    }
                }
                result.success(true)
            }

            "listSafTree" -> {
                val treeUriStr = call.argument<String>("treeUri")
                if (treeUriStr.isNullOrBlank()) {
                    result.error("INVALID_URI", "目录 URI 为空", null)
                    return
                }
                runIo(result) {
                    val items = listSafChildren(Uri.parse(treeUriStr))
                    postSuccess(result, items)
                }
            }

            "safWriteFile" -> {
                val treeUriStr = call.argument<String>("treeUri")
                val fileName = sanitizeFileName(call.argument<String>("fileName") ?: "backup.slotline.zip")
                val mimeType = (call.argument<String>("mimeType") ?: "application/octet-stream").trim()
                val sourceFilePath = call.argument<String>("sourceFilePath")
                if (treeUriStr.isNullOrBlank() || sourceFilePath.isNullOrBlank() || !File(sourceFilePath).exists()) {
                    result.error("INVALID_ARGS", "SAF 写入参数无效", null)
                    return
                }
                runIo(result) {
                    val written = writeToSafTree(Uri.parse(treeUriStr), fileName, mimeType, File(sourceFilePath))
                    postSuccess(result, written)
                }
            }

            "safReadFile" -> {
                val docUriStr = call.argument<String>("documentUri")
                val targetFilePath = call.argument<String>("targetFilePath")
                if (docUriStr.isNullOrBlank() || targetFilePath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "SAF 读取参数无效", null)
                    return
                }
                runIo(result) {
                    val target = File(targetFilePath)
                    target.parentFile?.mkdirs()
                    activity.contentResolver.openInputStream(Uri.parse(docUriStr))?.use { input ->
                        FileOutputStream(target).use { output ->
                            input.copyTo(output, bufferSize = 64 * 1024)
                        }
                    } ?: throw IllegalStateException("无法打开 SAF 文档输入流")
                    postSuccess(result, target.length())
                }
            }

            "safDeleteFile" -> {
                val docUriStr = call.argument<String>("documentUri")
                if (docUriStr.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                runIo(result) {
                    val deleted = try {
                        DocumentsContract.deleteDocument(activity.contentResolver, Uri.parse(docUriStr))
                    } catch (_: Exception) {
                        false
                    }
                    postSuccess(result, deleted)
                }
            }

            "secureWrite" -> {
                val key = call.argument<String>("key")
                val value = call.argument<String>("value")
                if (key.isNullOrBlank() || value == null) {
                    result.error("INVALID_ARGS", "安全存储键或值为空", null)
                    return
                }
                runIo(result) {
                    writeSecureValue(key, value)
                    postSuccess(result, true)
                }
            }

            "secureRead" -> {
                val key = call.argument<String>("key")
                if (key.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                runIo(result) {
                    val value = readSecureValue(key)
                    postSuccess(result, value)
                }
            }

            "secureDelete" -> {
                val key = call.argument<String>("key")
                if (!key.isNullOrBlank()) {
                    val prefs = activity.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
                    prefs.edit().remove(key).apply()
                }
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            REQ_CREATE_DOC -> {
                val callback = pendingCreateResult ?: return true
                val sourcePath = pendingCreateSourcePath
                pendingCreateResult = null
                pendingCreateSourcePath = null
                if (resultCode != Activity.RESULT_OK || data?.data == null || sourcePath == null) {
                    callback.success(null)
                    return true
                }
                val uri = data.data!!
                runIo(callback) {
                    val source = File(sourcePath)
                    activity.contentResolver.openOutputStream(uri, "wt")?.use { output ->
                        FileInputStream(source).use { input ->
                            input.copyTo(output, bufferSize = 64 * 1024)
                        }
                    } ?: throw IllegalStateException("无法打开目标文档写入流")
                    val displayName = queryDisplayName(uri) ?: source.name
                    postSuccess(
                        callback,
                        mapOf(
                            "uri" to uri.toString(),
                            "displayName" to displayName,
                            "bytes" to source.length(),
                        )
                    )
                }
                return true
            }

            REQ_OPEN_DOC -> {
                val callback = pendingOpenResult ?: return true
                pendingOpenResult = null
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    callback.success(null)
                    return true
                }
                val uri = data.data!!
                runIo(callback) {
                    val displayName = queryDisplayName(uri) ?: "imported-file"
                    val stageDir = File(activity.cacheDir, "import_staging").apply { mkdirs() }
                    val ext = displayName.substringAfterLast('.', "").take(12).replace(Regex("[^a-zA-Z0-9]"), "")
                    val stagedFile = File(stageDir, if (ext.isNotEmpty()) "${UUID.randomUUID()}.$ext" else "${UUID.randomUUID()}.bin")
                    activity.contentResolver.openInputStream(uri)?.use { input ->
                        FileOutputStream(stagedFile).use { output ->
                            input.copyTo(output, bufferSize = 64 * 1024)
                        }
                    } ?: throw IllegalStateException("无法读取所选文档")
                    postSuccess(
                        callback,
                        mapOf(
                            "uri" to uri.toString(),
                            "displayName" to displayName,
                            "tempPath" to stagedFile.absolutePath,
                            "bytes" to stagedFile.length(),
                        )
                    )
                }
                return true
            }

            REQ_OPEN_TREE -> {
                val callback = pendingTreeResult ?: return true
                pendingTreeResult = null
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    callback.success(null)
                    return true
                }
                val treeUri = data.data!!
                try {
                    val takeFlags = (data.flags and
                        (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION))
                    activity.contentResolver.takePersistableUriPermission(
                        treeUri,
                        if (takeFlags != 0) takeFlags else (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION),
                    )
                } catch (_: SecurityException) {
                    // 部分文档提供方只支持本次授权
                }
                val docId = try {
                    DocumentsContract.getTreeDocumentId(treeUri)
                } catch (_: Exception) {
                    treeUri.lastPathSegment ?: "外部目录"
                }
                val treeDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                val displayName = queryDisplayName(treeDocUri) ?: docId.substringAfterLast(':')
                callback.success(
                    mapOf(
                        "treeUri" to treeUri.toString(),
                        "displayName" to displayName,
                    )
                )
                return true
            }

            else -> return false
        }
    }

    private fun listSafChildren(treeUri: Uri): List<Map<String, Any?>> {
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        val result = mutableListOf<Map<String, Any?>>()
        activity.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idxId = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val idxName = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val idxMime = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val idxSize = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            val idxMod = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
            while (cursor.moveToNext()) {
                val docId = if (idxId >= 0) cursor.getString(idxId) else continue
                val mime = if (idxMime >= 0) cursor.getString(idxMime) else null
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                val name = if (idxName >= 0) cursor.getString(idxName) else docId
                val size = if (idxSize >= 0 && !cursor.isNull(idxSize)) cursor.getLong(idxSize) else 0L
                val lastMod = if (idxMod >= 0 && !cursor.isNull(idxMod)) cursor.getLong(idxMod) else 0L
                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                result.add(
                    mapOf(
                        "documentUri" to docUri.toString(),
                        "name" to name,
                        "mimeType" to (mime ?: "application/octet-stream"),
                        "size" to size,
                        "lastModifiedMs" to lastMod,
                    )
                )
            }
        }
        return result
    }

    private fun writeToSafTree(
        treeUri: Uri,
        fileName: String,
        mimeType: String,
        sourceFile: File,
    ): Map<String, Any?> {
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)
        val createdUri = DocumentsContract.createDocument(
            activity.contentResolver,
            parentUri,
            mimeType,
            fileName,
        ) ?: throw IllegalStateException("SAF 目录创建文件失败，请确认目录写权限仍然有效")
        activity.contentResolver.openOutputStream(createdUri, "wt")?.use { output ->
            FileInputStream(sourceFile).use { input ->
                input.copyTo(output, bufferSize = 64 * 1024)
            }
        } ?: throw IllegalStateException("无法写入 SAF 文件")
        val actualName = queryDisplayName(createdUri) ?: fileName
        return mapOf(
            "documentUri" to createdUri.toString(),
            "name" to actualName,
            "size" to sourceFile.length(),
        )
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun sanitizeFileName(raw: String): String {
        val cleaned = raw.trim().replace(Regex("[/\\\\:*?\"<>|]"), "_")
        return cleaned.ifEmpty { "slotline-export.bin" }
    }

    private fun getOrCreateKeystoreKey(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        val existing = ks.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing
        val keyGenerator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    private fun writeSecureValue(key: String, plainText: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKeystoreKey())
        val iv = cipher.iv
        val encrypted = cipher.doFinal(plainText.toByteArray(Charsets.UTF_8))
        val combined = ByteArray(iv.size + encrypted.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(encrypted, 0, combined, iv.size, encrypted.size)
        val encoded = Base64.encodeToString(combined, Base64.NO_WRAP)
        val prefs = activity.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(key, encoded).apply()
    }

    private fun readSecureValue(key: String): String? {
        val prefs = activity.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
        val encoded = prefs.getString(key, null) ?: return null
        return try {
            val combined = Base64.decode(encoded, Base64.NO_WRAP)
            if (combined.size <= GCM_IV_LEN) return null
            val iv = combined.copyOfRange(0, GCM_IV_LEN)
            val cipherText = combined.copyOfRange(GCM_IV_LEN, combined.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKeystoreKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
            String(cipher.doFinal(cipherText), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    private fun runIo(result: MethodChannel.Result, block: () -> Unit) {
        if (ioExecutor.isShutdown) {
            result.error("SHUTDOWN", "后台 I/O 线程已关闭", null)
            return
        }
        try {
            ioExecutor.execute {
                try {
                    block()
                } catch (e: Exception) {
                    postError(result, "IO_ERROR", e.message ?: "操作失败")
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error("SHUTDOWN", "后台 I/O 线程已关闭", null)
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        activity.runOnUiThread {
            if (!activity.isDestroyed && !activity.isFinishing) {
                result.success(value)
            }
        }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        activity.runOnUiThread {
            if (!activity.isDestroyed && !activity.isFinishing) {
                result.error(code, message, null)
            }
        }
    }
}
