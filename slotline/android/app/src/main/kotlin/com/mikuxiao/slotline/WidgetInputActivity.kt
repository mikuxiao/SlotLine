package com.mikuxiao.slotline

import android.animation.ValueAnimator
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.ViewTreeObserver
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.view.WindowManager
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.Toast
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 桌面小组件原位输入层（参照清单页零跳变原位激活效果）：
 * 1) Android 14–17 显式禁用 Activity 系统打开/关闭转场，并在 Launcher RemoteTransition（如 QuickstepLaunch）
 *    完成前保持内容透明，彻底杜绝系统转场将输入行从下方拖拽上移的视觉跳动；
 * 2) 严格贴合点击行 pixel-for-pixel 覆盖，无整框缩放弹跳与阴影光晕，虚线边框平滑转为实线主色框、
 *    左侧 `+` 原位切为空心圆；「记想法 / 新建节点」亦锚定至触发区域，键盘遮挡时以 WindowInsetsAnimation 1:1 跟手避让。
 */
class WidgetInputActivity : WidgetSurfaceActivity() {
    companion object {
        const val MODE_ADD = "add"
        const val MODE_EDIT = "edit"
        const val MODE_NODE = "node"
        const val MODE_IDEA = "idea"
        const val MODE_COMPLETE = "complete"
    }

    private val mode get() = intent.getStringExtra("mode") ?: MODE_ADD
    private val itemId get() = intent.getStringExtra("itemId")
    private var original: String? = null
    private lateinit var rootView: FrameLayout
    private lateinit var input: EditText
    private lateinit var editorRow: AgendaInputRow
    private lateinit var rowContainer: LinearLayout
    private lateinit var channel: MethodChannel
    private var target: Map<*, *>? = null
    private var submitWhenReady = false
    private var saving = false
    private var imeRequested = false
    private var positioned = false
    private var enterAnimationDone = false
    private var revealed = false
    private var imeAnimating = false
    private var isRecreating = false
    private var baseTopMargin = 0
    private var lastTargetY = Int.MIN_VALUE
    private var fallbackReveal: Runnable? = null
    private var imeRetry: Runnable? = null

    private fun dp(n: Int) = (resources.displayMetrics.density * n).roundToInt()

    private fun isEmulator(): Boolean {
        val fp = Build.FINGERPRINT.lowercase()
        val hw = Build.HARDWARE.lowercase()
        return fp.contains("generic") ||
            fp.contains("emulator") ||
            fp.contains("emu64") ||
            hw.contains("ranchu") ||
            hw.contains("goldfish")
    }

    private fun revealFallbackDelayMs(): Long {
        val scale = runCatching {
            Settings.Global.getFloat(contentResolver, Settings.Global.TRANSITION_ANIMATION_SCALE, 1f)
        }.getOrDefault(1f)
        if (scale <= 0f) return 0L
        val base = if (isEmulator()) 1500L else 420L
        return (base * scale).roundToInt().toLong().coerceIn(220L, 1800L)
    }

    private fun dispatchCompleteAndFinish(source: Intent) {
        val completeIntent = Intent(this, AgendaWidget::class.java)
            .setAction(AgendaWidget.COMPLETE_ITEM)
            .putExtra("id", source.getStringExtra("itemId"))
            .putExtra("date", source.getStringExtra("date"))
            .putExtra("key", source.getStringExtra("key"))
        sendBroadcast(completeIntent)
        finishImmediately()
    }

    private fun disableWindowTransitions() {
        if (Build.VERSION.SDK_INT >= 34) {
            overrideActivityTransition(OVERRIDE_TRANSITION_OPEN, 0, 0)
            overrideActivityTransition(OVERRIDE_TRANSITION_CLOSE, 0, 0)
        } else {
            @Suppress("DEPRECATION")
            overridePendingTransition(0, 0)
        }
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            window.decorView.contentSensitivity = View.CONTENT_SENSITIVITY_NOT_SENSITIVE
        }
        disableWindowTransitions()

        if (mode == MODE_COMPLETE) {
            dispatchCompleteAndFinish(intent)
            return
        }

        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
        }
        val dark = AgendaWidget.isDark(this)
        val root = FrameLayout(this).apply {
            setOnClickListener { if (!saving && revealed) finish() }
        }
        rootView = root
        val row = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            isClickable = true
            alpha = 0f
            visibility = View.INVISIBLE
        }
        rowContainer = row

        val nodeTitle = intent.getStringExtra("nodeTitle").orEmpty()
        val isPeriod = intent.getBooleanExtra("isPeriod", true)
        val hint = when (mode) {
            MODE_EDIT -> "修改日程标题"
            MODE_NODE -> "节点名称"
            MODE_IDEA -> "记想法（存入文件栏 · 想法）"
            else -> when {
                intent.getStringExtra("key").isNullOrEmpty() -> "节点名称"
                nodeTitle.isEmpty() -> "写下日程…"
                isPeriod -> "写下${nodeTitle}安排…"
                else -> "输入动作…"
            }
        }
        val confirm = if (mode == MODE_EDIT || mode == MODE_IDEA) "保存" else "添加"
        val fromSpacer = intent.getBooleanExtra("fromSpacer", false)
        val spacerGapDp = intent.getIntExtra("spacerGapDp", 0)
        val rawBounds = intent.sourceBounds?.let { Rect(it) }
        val alignedBounds = if (rawBounds != null &&
            (mode == MODE_ADD || mode == MODE_EDIT) &&
            rawBounds.width() >= dp(100)
        ) {
            if (mode == MODE_ADD && fromSpacer) {
                val targetBottom = rawBounds.top - dp(spacerGapDp)
                val targetTop = targetBottom - dp(42)
                if (targetTop >= 0) {
                    Rect(rawBounds.left, targetTop, rawBounds.right, targetBottom)
                } else {
                    null
                }
            } else if (rawBounds.height() <= dp(96)) {
                Rect(rawBounds).apply {
                    if (mode == MODE_EDIT) {
                        left -= dp(40)
                    }
                }
            } else {
                null
            }
        } else {
            null
        }
        // 原位覆盖时沿用点击行实际像素高，确保实线框与下方虚线框完全重合、不露重影边。
        val rowHeight = alignedBounds?.height()?.coerceIn(dp(38), dp(56)) ?: dp(42)

        val editor = AgendaInputRow(this, dark, hint, confirm, ::submit)
        editorRow = editor
        input = editor.input
        row.addView(editor, LinearLayout.LayoutParams(-1, rowHeight))
        root.addView(row, FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, rowHeight))
        setContentView(root)

        val visible = Rect()
        val origin = IntArray(2)

        fun computeVisibleBounds(insetsOverride: WindowInsets? = null): Boolean {
            root.getLocationOnScreen(origin)
            if (Build.VERSION.SDK_INT >= 30) {
                val insets = insetsOverride ?: root.rootWindowInsets
                if (insets != null && root.width > 0 && root.height > 0) {
                    val bars = insets.getInsets(
                        WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
                    )
                    val imeBottom = insets.getInsets(WindowInsets.Type.ime()).bottom
                    visible.set(
                        origin[0] + bars.left,
                        origin[1] + bars.top,
                        origin[0] + root.width - bars.right,
                        origin[1] + root.height - maxOf(bars.bottom, imeBottom),
                    )
                    return visible.width() > 0 && visible.height() > 0
                }
            }
            root.getWindowVisibleDisplayFrame(visible)
            return visible.width() > 0 && visible.height() > 0
        }

        fun applyPosition(animateShift: Boolean, insetsOverride: WindowInsets? = null): Boolean {
            if (!computeVisibleBounds(insetsOverride)) return false
            val symmetricPad = if (rawBounds != null) {
                val rightGap = visible.right - rawBounds.right
                if (rightGap in dp(12)..dp(48)) rightGap else dp(16)
            } else {
                dp(16)
            }
            val fallbackW = (visible.width() - symmetricPad * 2).coerceAtLeast(dp(180))
            val w = (alignedBounds?.width() ?: fallbackW).coerceIn(dp(160), visible.width())
            val x = (alignedBounds?.left ?: (visible.left + (visible.width() - w) / 2))
                .coerceIn(visible.left, maxOf(visible.left, visible.right - w))
            val preferredY = when {
                alignedBounds != null -> alignedBounds.top
                mode == MODE_IDEA && rawBounds != null -> rawBounds.bottom - rowHeight
                mode == MODE_NODE && rawBounds != null -> rawBounds.bottom + dp(6)
                else -> visible.top + (visible.height() / 3)
            }
            val targetY = preferredY.coerceIn(
                visible.top,
                maxOf(visible.top, visible.bottom - rowHeight - dp(4))
            )
            val lp = row.layoutParams as FrameLayout.LayoutParams

            if (!positioned) {
                positioned = true
                baseTopMargin = targetY - origin[1]
                lastTargetY = targetY
                lp.width = w
                lp.height = rowHeight
                lp.leftMargin = x - origin[0]
                lp.topMargin = baseTopMargin
                row.layoutParams = lp
                row.translationY = 0f
                revealIfReady()
                return true
            }

            if (lp.width != w || lp.leftMargin != x - origin[0]) {
                lp.width = w
                lp.leftMargin = x - origin[0]
                row.layoutParams = lp
            }
            if (targetY != lastTargetY) {
                lastTargetY = targetY
                val shift = (targetY - origin[1] - baseTopMargin).toFloat()
                if (animateShift && !imeAnimating && revealed &&
                    ValueAnimator.areAnimatorsEnabled() && abs(shift - row.translationY) > dp(2)
                ) {
                    row.animate()
                        .translationY(shift)
                        .setDuration(120)
                        .setInterpolator(DecelerateInterpolator(1.8f))
                        .start()
                } else {
                    row.animate().cancel()
                    row.translationY = shift
                }
            }
            return false
        }

        // 在首次绘制前完成精确排版，但保持不可见直至系统进入转场结束，避免被桌面转场拖拽移位。
        root.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                root.viewTreeObserver.removeOnPreDrawListener(this)
                return !applyPosition(animateShift = false)
            }
        })
        root.viewTreeObserver.addOnGlobalLayoutListener {
            if (positioned && !imeAnimating) applyPosition(animateShift = true)
        }

        if (Build.VERSION.SDK_INT >= 30) {
            var imeShown = false
            root.setOnApplyWindowInsetsListener { _, insets ->
                val shown = insets.isVisible(WindowInsets.Type.ime())
                if (positioned && !imeAnimating) {
                    applyPosition(animateShift = false, insetsOverride = insets)
                }
                if (imeShown && !shown && !saving &&
                    (input.text.isBlank() || input.text.toString().trim() == original)
                ) {
                    finish()
                }
                imeShown = shown
                insets
            }
            root.setWindowInsetsAnimationCallback(object : WindowInsetsAnimation.Callback(
                DISPATCH_MODE_CONTINUE_ON_SUBTREE
            ) {
                override fun onPrepare(animation: WindowInsetsAnimation) {
                    if (animation.typeMask and WindowInsets.Type.ime() != 0) {
                        imeAnimating = true
                    }
                }

                override fun onProgress(
                    insets: WindowInsets,
                    runningAnimations: MutableList<WindowInsetsAnimation>,
                ): WindowInsets {
                    if (positioned) {
                        applyPosition(animateShift = false, insetsOverride = insets)
                    }
                    return insets
                }

                override fun onEnd(animation: WindowInsetsAnimation) {
                    if (animation.typeMask and WindowInsets.Type.ime() != 0) {
                        imeAnimating = false
                        if (positioned) {
                            applyPosition(animateShift = false)
                        }
                    }
                }
            })
        }

        // 若是通过 onNewIntent 重建，窗口已在前台，无需等待进入转场；否则等待 onEnterAnimationComplete 并按设备设置合理兜底。
        if (state != null) {
            enterAnimationDone = true
        } else {
            val delayMs = revealFallbackDelayMs()
            if (delayMs == 0L) {
                enterAnimationDone = true
            } else {
                val fallback = Runnable {
                    if (!enterAnimationDone && !isFinishing && !isDestroyed) {
                        enterAnimationDone = true
                        revealIfReady()
                    }
                }
                fallbackReveal = fallback
                root.postDelayed(fallback, delayMs)
            }
        }

        WidgetRuntime.use(this) { engine ->
            if (!isFinishing && !isDestroyed) {
                channel = MethodChannel(engine.dartExecutor.binaryMessenger, "slotline/agenda")
                readTarget()
            }
        }
    }

    override fun onNewIntent(newIntent: Intent) {
        super.onNewIntent(newIntent)
        setIntent(newIntent)
        if (newIntent.getStringExtra("mode") == MODE_COMPLETE) {
            dispatchCompleteAndFinish(newIntent)
            return
        }
        // 兜底防定制 ROM 剥离 CLEAR_TASK：收到新意图时直接以最新 mode 与 sourceBounds 重建，杜绝停留在旧输入模式。
        isRecreating = true
        recreate()
    }

    override fun onStop() {
        super.onStop()
        // 离开前台（返回桌面/切应用/锁屏）立即销毁，防止隐藏任务栈残留导致后续点击全部复用到旧界面。
        if (!isRecreating && !isChangingConfigurations && !isFinishing && !isDestroyed) {
            finishImmediately()
        }
    }

    override fun onEnterAnimationComplete() {
        super.onEnterAnimationComplete()
        if (enterAnimationDone || isFinishing || isDestroyed) return
        enterAnimationDone = true
        fallbackReveal?.let { if (::rootView.isInitialized) rootView.removeCallbacks(it) }
        fallbackReveal = null
        revealIfReady()
    }

    private fun revealIfReady() {
        if (revealed || !positioned || !enterAnimationDone || isFinishing || isDestroyed) return
        revealed = true
        rowContainer.visibility = View.VISIBLE
        if (ValueAnimator.areAnimatorsEnabled()) {
            // 整框零缩放零位移，仅 90ms 轻柔切入蓝边实线并同步播放 `+ → ○` 切换动效。
            rowContainer.alpha = 0f
            rowContainer.animate()
                .alpha(1f)
                .setDuration(90)
                .setInterpolator(DecelerateInterpolator(1.6f))
                .start()
            editorRow.playFocusMorph()
        } else {
            rowContainer.alpha = 1f
        }
        requestImeIfReady()
    }

    private fun showKeyboardNow() {
        if (isFinishing || isDestroyed || !::input.isInitialized || !input.isAttachedToWindow || !hasWindowFocus()) {
            return
        }
        input.requestFocus()
        val imm = getSystemService(InputMethodManager::class.java)
        if (Build.VERSION.SDK_INT >= 30) {
            input.windowInsetsController?.show(WindowInsets.Type.ime())
        }
        imm?.showSoftInput(input, InputMethodManager.SHOW_IMPLICIT)
    }

    private fun requestImeIfReady() {
        if (imeRequested || !revealed || !hasWindowFocus() || !::input.isInitialized) return
        imeRequested = true
        input.post {
            showKeyboardNow()
            if (Build.VERSION.SDK_INT >= 30 && !isFinishing && !isDestroyed && ::rootView.isInitialized) {
                imeRetry?.let { rootView.removeCallbacks(it) }
                val retry = Runnable {
                    if (isFinishing || isDestroyed || saving || !hasWindowFocus()) return@Runnable
                    val visibleNow = rootView.rootWindowInsets?.isVisible(WindowInsets.Type.ime()) == true
                    if (!visibleNow) {
                        showKeyboardNow()
                    }
                }
                imeRetry = retry
                rootView.postDelayed(retry, 180L)
            }
        }
    }

    override fun finish() {
        fallbackReveal?.let { if (::rootView.isInitialized) rootView.removeCallbacks(it) }
        fallbackReveal = null
        imeRetry?.let { if (::rootView.isInitialized) rootView.removeCallbacks(it) }
        imeRetry = null
        if (::input.isInitialized && input.isAttachedToWindow) {
            if (Build.VERSION.SDK_INT >= 30) {
                input.windowInsetsController?.hide(WindowInsets.Type.ime())
            } else {
                getSystemService(InputMethodManager::class.java)
                    ?.hideSoftInputFromWindow(input.windowToken, 0)
            }
        }
        if (revealed && ::rowContainer.isInitialized && rowContainer.isShown && ValueAnimator.areAnimatorsEnabled()) {
            finishWithAnimatedView(rowContainer)
        } else {
            finishImmediately()
        }
    }

    private fun finishWithAnimatedView(view: View) {
        if (isClosingSurface) return
        markClosingSurface()
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        // 无压缩变形，纯 85ms 柔和溶出回原位虚线框。
        view.animate()
            .alpha(0f)
            .setDuration(85)
            .setInterpolator(AccelerateInterpolator(1.5f))
            .withEndAction { finishImmediately() }
            .start()
    }

    override fun onDestroy() {
        fallbackReveal?.let { if (::rootView.isInitialized) rootView.removeCallbacks(it) }
        fallbackReveal = null
        imeRetry?.let { if (::rootView.isInitialized) rootView.removeCallbacks(it) }
        imeRetry = null
        super.onDestroy()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) return
        requestImeIfReady()
    }

    private fun readTarget() {
        val args = mapOf(
            "desktop" to true,
            "key" to intent.getStringExtra("key"),
            "date" to intent.getStringExtra("date"),
            "id" to itemId,
        )
        fun ready(value: Map<*, *>) {
            target = value
            if (submitWhenReady) submit()
        }
        when (mode) {
            MODE_EDIT -> channel.invokeMethod("editTarget", args, callback {
                original = it as String
                if (input.text.isEmpty()) {
                    input.setText(original)
                    input.setSelection(input.length())
                }
                ready(args)
            })
            MODE_NODE, MODE_IDEA -> ready(args)
            else -> {
                if (!intent.getStringExtra("key").isNullOrEmpty() &&
                    !intent.getStringExtra("date").isNullOrEmpty()
                ) {
                    ready(args)
                } else {
                    channel.invokeMethod("read", args, callback {
                        val data = it as Map<*, *>
                        if (data["key"] == null) input.hint = "节点名称"
                        ready(data)
                    })
                }
            }
        }
    }

    private fun submit() {
        val text = input.text.toString().trim()
        if (saving) return
        if (text.isEmpty() || (mode == MODE_EDIT && text == original)) {
            finish()
            return
        }
        val data = target ?: run {
            submitWhenReady = true
            return
        }
        saving = true
        input.isEnabled = false
        val method = when (mode) {
            MODE_EDIT -> "rename"
            MODE_NODE -> "node"
            MODE_IDEA -> "idea"
            else -> if (data["key"] == null) "node" else "event"
        }
        val payload = mapOf(
            "desktop" to true,
            "text" to text,
            "key" to data["key"],
            "date" to data["date"],
            "id" to itemId,
            "original" to original,
        )
        channel.invokeMethod(method, payload, callback {
            if (method == "idea") {
                Toast.makeText(this@WidgetInputActivity, "已存入文件栏 · 想法", Toast.LENGTH_SHORT).show()
            }
            finish()
        })
    }

    private fun callback(done: (Any?) -> Unit) = object : MethodChannel.Result {
        override fun success(result: Any?) {
            if (!isFinishing && !isDestroyed) done(result)
        }

        override fun error(code: String, message: String?, details: Any?) {
            if (isFinishing || isDestroyed) return
            sendBroadcast(Intent(this@WidgetInputActivity, AgendaWidget::class.java).setAction(AgendaWidget.REFRESH))
            val tip = message?.takeIf { it.isNotBlank() } ?: "操作失败，请重试"
            Toast.makeText(this@WidgetInputActivity, tip, Toast.LENGTH_SHORT).show()
            if (saving) {
                saving = false
                submitWhenReady = false
                input.isEnabled = true
                input.requestFocus()
            } else {
                finish()
            }
        }

        override fun notImplemented() = error("", "操作暂不可用", null)
    }
}
