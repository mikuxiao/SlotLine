package com.mikuxiao.slotline

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.view.View
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class MainActivity : FlutterActivity() {
    companion object {
        const val EXTRA_OPEN_ROUTE = "openRoute"
        private const val MEDIA_CHANNEL = "slotline/media_picker"
        private const val REQ_PICK_IMAGE = 9101
    }

    private val agenda = FloatingAgenda(this)
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val backupBridge = BackupPlatformBridge(this, ioExecutor)
    private var pendingImageResult: MethodChannel.Result? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine? = WidgetRuntime.engine

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        allowScreenCapture()
        enableHighRefreshRate()
        handleWidgetLaunchIntent(intent)
    }

    /** 显式放开截屏/录屏与最近任务预览，避免 Android 15+ 敏感内容自动保护误拦。 */
    private fun allowScreenCapture() {
        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            window.decorView.contentSensitivity = View.CONTENT_SENSITIVITY_NOT_SENSITIVE
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleWidgetLaunchIntent(intent)
    }

    private fun handleWidgetLaunchIntent(intent: Intent?) {
        val route = intent?.getStringExtra(EXTRA_OPEN_ROUTE)?.takeIf { it.isNotBlank() } ?: return
        intent.removeExtra(EXTRA_OPEN_ROUTE)
        if (route == "/desktop-widget") {
            val widgetId = intent.getIntExtra("widget", AppWidgetManager.INVALID_APPWIDGET_ID)
            if (widgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
                AgendaWidget.exitChoosing(applicationContext, widgetId)
            }
        }
        WidgetRuntime.openRoute(route)
    }

    override fun onResume() {
        super.onResume()
        agenda.resume()
    }

    override fun onStop() {
        super.onStop()
        if (!isFinishing && !isChangingConfigurations) agenda.show()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (WidgetRuntime.activity === this) {
            WidgetRuntime.activity = null
            backupBridge.disconnect(flutterEngine.dartExecutor.binaryMessenger)
            for (name in listOf(MEDIA_CHANNEL, "slotline/agenda")) {
                MethodChannel(flutterEngine.dartExecutor.binaryMessenger, name).setMethodCallHandler(null)
            }
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        pendingImageResult = null
        agenda.hide()
        ioExecutor.shutdown()
        super.onDestroy()
    }

    /// 主动请求当前分辨率下的最高屏幕刷新率（90Hz / 120Hz / 144Hz），
    /// 避免部分机型对非白名单 Flutter 应用锁死 60Hz（单帧延迟由 16.67ms 降至 8.33ms/6.94ms）。
    private fun enableHighRefreshRate() {
        try {
            val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val currentMode = currentDisplay.mode ?: return
            val bestMode = currentDisplay.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: return
            if (bestMode.modeId != currentMode.modeId &&
                bestMode.refreshRate > currentMode.refreshRate
            ) {
                val params: WindowManager.LayoutParams = window.attributes
                params.preferredDisplayModeId = bestMode.modeId
                window.attributes = params
            }
        } catch (_: Exception) {
            // 部分定制 ROM 不支持切换刷新率时安全静默降级
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        agenda.connect(flutterEngine.dartExecutor.binaryMessenger)
        backupBridge.connect(flutterEngine.dartExecutor.binaryMessenger)
        WidgetRuntime.attach(flutterEngine, applicationContext)
        WidgetRuntime.activity = this
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "pickImage") {
                    if (pendingImageResult != null) {
                        result.error("BUSY", "Image picker already active", null)
                        return@setMethodCallHandler
                    }
                    pendingImageResult = result
                    launchSystemImagePicker()
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun launchSystemImagePicker() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                type = "image/*"
            }
        } else {
            Intent(Intent.ACTION_GET_CONTENT).apply {
                type = "image/*"
                addCategory(Intent.CATEGORY_OPENABLE)
            }
        }
        try {
            startActivityForResult(intent, REQ_PICK_IMAGE)
        } catch (_: Exception) {
            pendingImageResult?.success(null)
            pendingImageResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (backupBridge.onActivityResult(requestCode, resultCode, data)) return
        if (requestCode != REQ_PICK_IMAGE) return
        val callback = pendingImageResult ?: return
        pendingImageResult = null
        if (resultCode != Activity.RESULT_OK) {
            callback.success(null)
            return
        }
        val uri: Uri? = data?.data
        if (uri == null) {
            callback.success(null)
            return
        }
        // 将大图片文件流拷贝与 SHA-256 持久化归档移出 UI 主线程，消除选图返回瞬间卡顿
        if (ioExecutor.isShutdown) {
            callback.success(null)
            return
        }
        try {
            ioExecutor.execute {
                val copied = copyUriToPersistentAttachment(uri)
                runOnUiThread {
                    if (!isDestroyed && !isFinishing) {
                        callback.success(copied)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            if (!isDestroyed && !isFinishing) {
                callback.success(null)
            }
        }
    }

    /**
     * 将系统选图结果按 SHA-256 内容寻址落盘至应用私有持久化目录 `files/attachments/<sha256>.<ext>`，
     * 避免被系统清理缓存抹除，并与全量备份包的 `asset://<sha256>.<ext>` 引用完全对齐。
     */
    private fun copyUriToPersistentAttachment(uri: Uri): String? {
        return try {
            val dir = File(filesDir, "attachments")
            if (!dir.exists()) dir.mkdirs()
            val ext = when (contentResolver.getType(uri)?.lowercase()) {
                "image/png" -> "png"
                "image/webp" -> "webp"
                "image/gif" -> "gif"
                "image/heic", "image/heif" -> "heic"
                else -> "jpg"
            }
            val tmpFile = File(dir, ".tmp_${UUID.randomUUID()}.$ext")
            val digest = MessageDigest.getInstance("SHA-256")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(tmpFile).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buffer)
                        if (n <= 0) break
                        digest.update(buffer, 0, n)
                        output.write(buffer, 0, n)
                    }
                }
            } ?: run {
                tmpFile.delete()
                return null
            }
            val hashHex = digest.digest().joinToString("") { "%02x".format(it) }
            val outFile = File(dir, "$hashHex.$ext")
            if (outFile.exists()) {
                tmpFile.delete()
            } else if (!tmpFile.renameTo(outFile)) {
                tmpFile.copyTo(outFile, overwrite = true)
                tmpFile.delete()
            }
            outFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }
}
