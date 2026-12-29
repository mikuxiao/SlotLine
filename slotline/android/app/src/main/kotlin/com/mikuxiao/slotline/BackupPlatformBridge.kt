package com.mikuxiao.slotline

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.KeyStore
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 零存储危险权限的原生数据管理桥接（应用级单例，兼容前台与 WorkManager 无头后台引擎）：
 * - 纯 Context 能力（Keystore 安全存储、SAF 目录读写/删除、设备与版本信息、网络类型检测、WorkManager 定时调度）
 *   随单例 [WidgetRuntime] 引擎常驻，后台冷启动也能零障碍运行；
 * - 交互式系统文件/目录选择器与分享面板按需绑定当前活跃 [Activity]。
 * 所有大文件载荷均通过应用私有临时文件路径传递，避开 Android Binder 1MB 传输上限。
 */
internal object BackupPlatformBridge {
    const val CHANNEL_NAME = "slotline/backup_platform"
    private const val REQ_CREATE_DOC = 9201
    private const val REQ_OPEN_DOC = 9202
    private const val REQ_OPEN_TREE = 9203

    private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
    private const val KEY_ALIAS = "slotline_backup_keystore_v1"
    private const val SECURE_PREFS_NAME = "slotline_secure_vault"
    private const val GCM_IV_LEN = 12
    private const val GCM_TAG_BITS = 128

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor: ExecutorService = Executors.newFixedThreadPool(2)

    @Volatile
    private var appContext: Context? = null

    @Volatile
    private var currentActivity: Activity? = null

    private var attachedEngine: FlutterEngine? = null
    private var pendingCreateResult: MethodChannel.Result? = null
    private var pendingCreateSourcePath: String? = null
    private var pendingOpenResult: MethodChannel.Result? = null
    private var pendingTreeResult: MethodChannel.Result? = null

    fun attachEngine(engine: FlutterEngine, context: Context) {
        appContext = context.applicationContext
        if (attachedEngine === engine) return
        attachedEngine = engine
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler(::handleCall)
    }

    fun attachActivity(activity: Activity) {
        appContext = activity.applicationContext
        currentActivity = activity
    }

    fun detachActivity(activity: Activity) {
        if (currentActivity === activity) {
            currentActivity = null
            pendingCreateResult = null
            pendingCreateSourcePath = null
            pendingOpenResult = null
            pendingTreeResult = null
        }
    }

    private fun requireContext(): Context =
        appContext ?: currentActivity?.applicationContext
            ?: throw IllegalStateException("应用上下文尚未初始化")

    private fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        val ctx = try {
            requireContext()
        } catch (e: Exception) {
            result.error("NO_CONTEXT", e.message, null)
            return
        }

        when (call.method) {
            "getDeviceInfo" -> {
                val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
                val model = Build.MODEL?.trim().orEmpty()
                val label = when {
                    manufacturer.isEmpty() -> model.ifEmpty { "Android" }
                    model.startsWith(manufacturer, ignoreCase = true) -> model
                    else -> "$manufacturer $model".trim()
                }
                val (appVersion, buildNumber) = readPackageVersion(ctx)
                result.success(
                    mapOf(
                        "platform" to "android",
                        "label" to label,
                        "filesDir" to ctx.filesDir.absolutePath,
                        "cacheDir" to ctx.cacheDir.absolutePath,
                        "appVersion" to appVersion,
                        "buildNumber" to buildNumber,
                    )
                )
            }

            "syncScheduledBackup" -> {
                val args = (call.arguments as? Map<*, *>) ?: emptyMap<Any?, Any?>()
                runIo(result) {
                    val status = BackupScheduleManager.syncSchedule(ctx, args)
                    postSuccess(result, status)
                }
            }

            "isOnUnmeteredNetwork" -> {
                result.success(isOnUnmeteredNetwork(ctx))
            }

            "createDocument" -> {
                val activity = currentActivity
                if (activity == null || activity.isFinishing || activity.isDestroyed) {
                    result.error("NO_ACTIVITY", "当前无前台界面，无法弹出保存对话框", null)
                    return
                }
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
                val activity = currentActivity
                if (activity == null || activity.isFinishing || activity.isDestroyed) {
                    result.error("NO_ACTIVITY", "当前无前台界面，无法弹出文件选择器", null)
                    return
                }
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
                val activity = currentActivity
                if (activity == null || activity.isFinishing || activity.isDestroyed) {
                    result.error("NO_ACTIVITY", "当前无前台界面，无法调起分享面板", null)
                    return
                }
                val sourceFilePath = call.argument<String>("sourceFilePath")
                val fileName = sanitizeFileName(call.argument<String>("fileName") ?: "slotline-backup.slotline.zip")
                val mimeType = (call.argument<String>("mimeType") ?: "application/octet-stream").trim()
                val subject = call.argument<String>("subject") ?: fileName
                if (sourceFilePath.isNullOrBlank() || !File(sourceFilePath).exists()) {
                    result.error("INVALID_SOURCE", "待分享文件不存在", null)
                    return
                }
                runIo(result) {
                    val shareDir = File(ctx.cacheDir, "shared_exports").apply { mkdirs() }
                    val staged = File(shareDir, fileName)
                    FileInputStream(File(sourceFilePath)).use { input ->
                        FileOutputStream(staged).use { output ->
                            input.copyTo(output, bufferSize = 64 * 1024)
                        }
                    }
                    val uri = FileProvider.getUriForFile(
                        ctx,
                        "${ctx.packageName}.fileprovider",
                        staged,
                    )
                    mainHandler.post {
                        val active = currentActivity
                        if (active == null || active.isDestroyed || active.isFinishing) {
                            result.success(false)
                            return@post
                        }
                        try {
                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                type = mimeType
                                putExtra(Intent.EXTRA_STREAM, uri)
                                putExtra(Intent.EXTRA_SUBJECT, subject)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            active.startActivity(Intent.createChooser(sendIntent, "分享备份文件"))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message, null)
                        }
                    }
                }
            }

            "pickSafTree" -> {
                val activity = currentActivity
                if (activity == null || activity.isFinishing || activity.isDestroyed) {
                    result.error("NO_ACTIVITY", "当前无前台界面，无法弹出目录选择器", null)
                    return
                }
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
                        ctx.contentResolver.releasePersistableUriPermission(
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
                    val items = listSafChildren(ctx, Uri.parse(treeUriStr))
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
                    val written = writeToSafTree(ctx, Uri.parse(treeUriStr), fileName, mimeType, File(sourceFilePath))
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
                    ctx.contentResolver.openInputStream(Uri.parse(docUriStr))?.use { input ->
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
                        DocumentsContract.deleteDocument(ctx.contentResolver, Uri.parse(docUriStr))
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
                    writeSecureValue(ctx, key, value)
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
                    val value = readSecureValue(ctx, key)
                    postSuccess(result, value)
                }
            }

            "secureDelete" -> {
                val key = call.argument<String>("key")
                if (!key.isNullOrBlank()) {
                    val prefs = ctx.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
                    prefs.edit().remove(key).apply()
                }
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val ctx = appContext ?: currentActivity?.applicationContext ?: return false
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
                    ctx.contentResolver.openOutputStream(uri, "wt")?.use { output ->
                        FileInputStream(source).use { input ->
                            input.copyTo(output, bufferSize = 64 * 1024)
                        }
                    } ?: throw IllegalStateException("无法打开目标文档写入流")
                    val displayName = queryDisplayName(ctx, uri) ?: source.name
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
                    val displayName = queryDisplayName(ctx, uri) ?: "imported-file"
                    val stageDir = File(ctx.cacheDir, "import_staging").apply { mkdirs() }
                    val ext = displayName.substringAfterLast('.', "").take(12).replace(Regex("[^a-zA-Z0-9]"), "")
                    val stagedFile = File(stageDir, if (ext.isNotEmpty()) "${UUID.randomUUID()}.$ext" else "${UUID.randomUUID()}.bin")
                    ctx.contentResolver.openInputStream(uri)?.use { input ->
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
                    ctx.contentResolver.takePersistableUriPermission(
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
                val displayName = queryDisplayName(ctx, treeDocUri) ?: docId.substringAfterLast(':')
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

    private fun readPackageVersion(ctx: Context): Pair<String, Long> {
        return try {
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ctx.packageManager.getPackageInfo(
                    ctx.packageName,
                    PackageManager.PackageInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                ctx.packageManager.getPackageInfo(ctx.packageName, 0)
            }
            val versionName = info.versionName?.trim().orEmpty()
            val buildNumber = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
            versionName to buildNumber
        } catch (_: Exception) {
            "" to 0L
        }
    }

    private fun isOnUnmeteredNetwork(ctx: Context): Boolean {
        return try {
            val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            val active = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(active) ?: return false
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        } catch (_: Exception) {
            false
        }
    }

    private fun listSafChildren(ctx: Context, treeUri: Uri): List<Map<String, Any?>> {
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
        ctx.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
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
        ctx: Context,
        treeUri: Uri,
        fileName: String,
        mimeType: String,
        sourceFile: File,
    ): Map<String, Any?> {
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)
        val createdUri = DocumentsContract.createDocument(
            ctx.contentResolver,
            parentUri,
            mimeType,
            fileName,
        ) ?: throw IllegalStateException("SAF 目录创建文件失败，请确认目录写权限仍然有效")
        ctx.contentResolver.openOutputStream(createdUri, "wt")?.use { output ->
            FileInputStream(sourceFile).use { input ->
                input.copyTo(output, bufferSize = 64 * 1024)
            }
        } ?: throw IllegalStateException("无法写入 SAF 文件")
        val actualName = queryDisplayName(ctx, createdUri) ?: fileName
        return mapOf(
            "documentUri" to createdUri.toString(),
            "name" to actualName,
            "size" to sourceFile.length(),
        )
    }

    private fun queryDisplayName(ctx: Context, uri: Uri): String? {
        return try {
            ctx.contentResolver.query(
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

    private fun writeSecureValue(ctx: Context, key: String, plainText: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKeystoreKey())
        val iv = cipher.iv
        val encrypted = cipher.doFinal(plainText.toByteArray(Charsets.UTF_8))
        val combined = ByteArray(iv.size + encrypted.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(encrypted, 0, combined, iv.size, encrypted.size)
        val encoded = Base64.encodeToString(combined, Base64.NO_WRAP)
        val prefs = ctx.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(key, encoded).apply()
    }

    private fun readSecureValue(ctx: Context, key: String): String? {
        val prefs = ctx.getSharedPreferences(SECURE_PREFS_NAME, Context.MODE_PRIVATE)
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
        mainHandler.post {
            result.success(value)
        }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post {
            result.error(code, message, null)
        }
    }
}
