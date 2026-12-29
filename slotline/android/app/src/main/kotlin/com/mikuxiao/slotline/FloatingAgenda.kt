package com.mikuxiao.slotline

import android.app.Activity
import android.content.Intent
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.TextUtils
import android.view.*
import android.view.WindowManager.LayoutParams as Params
import android.view.inputmethod.InputMethodManager
import android.widget.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.roundToInt

/** Lives with the Flutter activity so edits go through the same repository and providers. */
class FloatingAgenda(private val app: Activity) {
    private inner class FloatingPanel : LinearLayout(app) {
        init {
            orientation = VERTICAL
        }

        override fun dispatchKeyEvent(event: KeyEvent): Boolean {
            if (event.keyCode == KeyEvent.KEYCODE_BACK && inlineAction != null && !saving) {
                if (event.action == KeyEvent.ACTION_UP) {
                    deactivateInline(saveDraft = true)
                }
                return true
            }
            return super.dispatchKeyEvent(event)
        }
    }

    private val prefs by lazy { app.getSharedPreferences("agenda", 0) }
    private val wm get() = app.windowManager
    private lateinit var channel: MethodChannel
    private var permission: MethodChannel.Result? = null
    private var root: FloatingPanel? = null
    private lateinit var params: Params
    private var expanded = false
    private var choosing = false
    private var inlineAction: String? = null
    private var saving = false
    private var scrollTaskListToBottom = false
    private var inlineSlot: FrameLayout? = null
    private var activeEditor: AgendaInputRow? = null
    private var syncInlineChrome: (() -> Unit)? = null
    private var focusListener: ViewTreeObserver.OnWindowFocusChangeListener? = null
    private val drafts = mutableMapOf<String, String>()
    private var keepDraft: (() -> Unit)? = null
    private var manual: String? = null
    private var data: Map<*, *> = emptyMap<Any, Any>()
    private var generation = 0
    private fun dp(n: Int) = (app.resources.displayMetrics.density * n).roundToInt()
    private fun dp(n: Float) = (app.resources.displayMetrics.density * n).roundToInt()
    private val width get() = app.resources.displayMetrics.widthPixels
    private val height get() = app.resources.displayMetrics.heightPixels

    fun connect(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "slotline/agenda")
        channel.setMethodCallHandler { call, result ->
            if (call.method != "enabled") return@setMethodCallHandler result.notImplemented()
            val value = call.arguments as? Boolean
            if (value == true && !Settings.canDrawOverlays(app)) {
                permission = result
                try {
                    app.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:" + app.packageName)))
                } catch (_: RuntimeException) {
                    permission = null
                    result.error("permission", "无法打开系统授权页", null)
                }
            } else {
                if (value != null) prefs.edit().putBoolean("enabled", value).apply()
                result.success(enabled())
            }
        }
    }

    private fun enabled() = prefs.getBoolean("enabled", false) && Settings.canDrawOverlays(app)

    fun resume() {
        hide()
        permission?.let {
            val granted = Settings.canDrawOverlays(app)
            prefs.edit().putBoolean("enabled", granted).apply()
            it.success(granted)
            permission = null
        }
    }

    fun show() {
        if (root != null || permission != null || !enabled() || !::channel.isInitialized) return
        expanded = false
        choosing = false
        inlineAction = null
        saving = false
        scrollTaskListToBottom = false
        manual = null
        params = Params(dp(184), Params.WRAP_CONTENT, Params.TYPE_APPLICATION_OVERLAY,
            Params.FLAG_NOT_FOCUSABLE or Params.FLAG_NOT_TOUCH_MODAL or
                Params.FLAG_WATCH_OUTSIDE_TOUCH,
            PixelFormat.TRANSLUCENT).apply {
            gravity = Gravity.TOP or Gravity.START
            x = prefs.getInt("x", this@FloatingAgenda.width - dp(196))
            y = prefs.getInt("y", this@FloatingAgenda.height / 4)
        }
        val panel = FloatingPanel().apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                contentSensitivity = View.CONTENT_SENSITIVITY_NOT_SENSITIVE
            }
            elevation = dp(9).toFloat()
            setOnTouchListener { _, event ->
                if (event.actionMasked != MotionEvent.ACTION_OUTSIDE) false
                else {
                    if (expanded) minimize()
                    true
                }
            }
            setOnClickListener {
                if (inlineAction != null && !saving) deactivateInline(saveDraft = true)
            }
        }
        root = panel
        try {
            wm.addView(panel, params)
        } catch (_: RuntimeException) {
            root = null
            return
        }
        refresh()
    }

    private fun clearFocusListener() {
        val panel = root ?: return
        focusListener?.let {
            if (panel.viewTreeObserver.isAlive) {
                panel.viewTreeObserver.removeOnWindowFocusChangeListener(it)
            }
        }
        focusListener = null
    }

    private fun hideKeyboard() {
        val panel = root ?: return
        if (Build.VERSION.SDK_INT >= 30) {
            panel.windowInsetsController?.hide(WindowInsets.Type.ime())
        }
        app.getSystemService(InputMethodManager::class.java)
            ?.hideSoftInputFromWindow(panel.windowToken, 0)
    }

    private fun resetInlineState(saveDraft: Boolean) {
        if (saveDraft) keepDraft?.invoke()
        keepDraft = null
        saving = false
        inlineAction = null
        activeEditor = null
        inlineSlot = null
        syncInlineChrome = null
        clearFocusListener()
        hideKeyboard()
    }

    private fun minimize() {
        if (root == null) return
        resetInlineState(saveDraft = true)
        expanded = false
        choosing = false
        // Reuse the snapshot immediately, including while a write is in flight.
        render()
    }

    fun hide() {
        resetInlineState(saveDraft = true)
        saving = false
        choosing = false
        scrollTaskListToBottom = false
        generation++
        root?.let {
            it.removeCallbacks(tick)
            if (it.isAttachedToWindow) wm.removeViewImmediate(it)
        }
        root = null
        data = emptyMap<Any, Any>()
    }

    private val tick = Runnable { refresh() }

    private fun scheduleTick() {
        val panel = root ?: return
        panel.removeCallbacks(tick)
        panel.postDelayed(tick, 60500L - System.currentTimeMillis() % 60000L)
    }

    private fun request(action: String, args: Map<String, Any?>, failure: () -> Unit, done: (Any?) -> Unit) {
        val token = ++generation
        root?.removeCallbacks(tick)
        channel.invokeMethod(action, args, object : MethodChannel.Result {
            override fun success(result: Any?) { if (token == generation) done(result) }
            override fun error(code: String, message: String?, details: Any?) {
                if (token == generation) failure()
            }
            override fun notImplemented() = error("", null, null)
        })
    }

    private fun refresh() {
        request("read", mapOf("key" to manual), {
            data = mapOf("title" to "读取失败，点此重试")
            render()
        }) {
            data = it as Map<*, *>
            if (manual != data["key"]) manual = null
            render()
        }
    }

    private fun column() = LinearLayout(app).apply { orientation = LinearLayout.VERTICAL }
    private fun row() = LinearLayout(app).apply { gravity = Gravity.CENTER_VERTICAL }
    private val dark get() = data["dark"] == true
    private val paper get() = if (dark) 0xff1e1e1e.toInt() else -1
    private val ink get() = if (dark) 0xfff5f5f5.toInt() else 0xff1f2937.toInt()
    private val muted get() = if (dark) 0xffaaaaaa.toInt() else 0xff6b7280.toInt()
    private val line get() = if (dark) 0xff393939.toInt() else 0xffe5e7eb.toInt()
    private val surface get() = if (dark) 0xff282828.toInt() else 0xfff5f6f8.toInt()
    private val blue get() = if (dark) 0xff90bcff.toInt() else 0xff174ea6.toInt()
    private val pale get() = if (dark) 0xff203453.toInt() else 0xffe8f0fe.toInt()
    private val nodes get() = (data["nodes"] as? List<*>)?.filterIsInstance<Map<*, *>>().orEmpty()
    private val selected get() = nodes.firstOrNull { it["key"] == data["key"] }
    private val font by lazy {
        android.graphics.Typeface.createFromAsset(app.assets, "flutter_assets/fonts/MaterialIcons-Regular.otf")
    }
    private fun Map<*, *>?.number(name: String, fallback: Int) =
        (this?.get(name) as? Number)?.toInt() ?: fallback

    private fun rounded(fill: Int, radius: Int, edge: Int? = null) = GradientDrawable().apply {
        setColor(fill)
        cornerRadius = dp(radius).toFloat()
        if (edge != null) setStroke(dp(1), edge)
    }

    private fun label(value: String, size: Int = 14, color: Int = ink, bold: Boolean = false) =
        TextView(app).apply {
            text = value
            textSize = size.toFloat()
            setTextColor(color)
            gravity = Gravity.CENTER_VERTICAL
            if (bold) typeface = android.graphics.Typeface.DEFAULT_BOLD
            maxLines = 1
            includeFontPadding = false
            ellipsize = TextUtils.TruncateAt.END
        }

    private fun icon(name: String, size: Int, color: Int = muted, code: Int? = null): TextView {
        val glyph = code ?: (data["icons"] as? Map<*, *>).number(name, 0)
        return label(String(Character.toChars(glyph)), size, color).apply {
            typeface = font
            gravity = Gravity.CENTER
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
    }

    private fun LinearLayout.gap(n: Int) = addView(Space(app), dp(n), dp(n))
    private fun LinearLayout.flex(v: View) = addView(v, LinearLayout.LayoutParams(0, -2, 1f))
    private fun LinearLayout.control(name: String, description: String, click: () -> Unit): TextView {
        val glyph = icon(name, 19).apply {
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
            contentDescription = description
            tooltipText = description
            setOnClickListener { click() }
        }
        addView(glyph, dp(34), dp(40))
        return glyph
    }

    private fun LinearLayout.badge(node: Map<*, *>?) {
        addView(icon("nodes", 16, node.number("accent", blue), (node?.get("icon") as? Int)).apply {
            background = rounded(node.number("badge", pale), 14)
        }, dp(28), dp(28))
        gap(8)
    }

    private fun LinearLayout.shortcut(name: String, description: String, primary: Boolean = false, click: () -> Unit): TextView {
        val glyph = icon(name, 18, if (primary) blue else ink).apply {
            background = rounded(if (primary) pale else surface, 11, if (primary) null else line)
        }
        addView(FrameLayout(app).apply {
            addView(glyph, FrameLayout.LayoutParams(dp(32), dp(30), Gravity.CENTER))
            contentDescription = description
            tooltipText = description
            setOnClickListener { click() }
        }, dp(40), dp(40))
        return glyph
    }

    private fun layout(editing: Boolean = false) {
        val panel = root ?: return
        params.width = minOf(width - dp(12), dp(if (expanded) 252 else 202))
        params.flags = if (editing) params.flags and Params.FLAG_NOT_FOCUSABLE.inv()
            else params.flags or Params.FLAG_NOT_FOCUSABLE
        params.softInputMode = if (editing) Params.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
            Params.SOFT_INPUT_ADJUST_PAN else Params.SOFT_INPUT_STATE_UNSPECIFIED
        panel.measure(View.MeasureSpec.makeMeasureSpec(params.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.UNSPECIFIED)
        move(params.x, params.y, panel.measuredHeight)
    }

    private fun move(x: Int, y: Int, h: Int) {
        val panel = root ?: return
        params.x = x.coerceIn(dp(6), (width - params.width - dp(6)).coerceAtLeast(dp(6)))
        params.y = y.coerceIn(0, (height - h - dp(84)).coerceAtLeast(0))
        try {
            wm.updateViewLayout(panel, params)
        } catch (_: RuntimeException) {
            hide()
        }
    }

    private fun draggable(view: View) {
        var x = 0
        var y = 0
        var startX = 0f
        var startY = 0f
        var moved = false
        val slop = ViewConfiguration.get(app).scaledTouchSlop
        view.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startX = e.rawX
                    startY = e.rawY
                    x = params.x
                    y = params.y
                    moved = false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (e.rawX - startX).roundToInt()
                    val dy = (e.rawY - startY).roundToInt()
                    if (abs(dx) > slop || abs(dy) > slop) moved = true
                    if (moved) move(x + dx, y + dy, root?.height ?: 0)
                }
                MotionEvent.ACTION_UP -> if (!moved) v.performClick() else
                    prefs.edit().putInt("x", params.x).putInt("y", params.y).apply()
            }
            true
        }
    }

    private fun LinearLayout.listOfRows(rows: List<View>, scrollToBottom: Boolean = false) {
        val content = column()
        rows.forEachIndexed { index, view ->
            if (index > 0) content.gap(4)
            content.addView(view)
        }
        val scroll = ScrollView(app).apply { addView(content) }
        content.measure(View.MeasureSpec.makeMeasureSpec(dp(232), View.MeasureSpec.AT_MOST),
            View.MeasureSpec.UNSPECIFIED)
        addView(scroll, LinearLayout.LayoutParams(-1, minOf(content.measuredHeight, dp(228), this@FloatingAgenda.height / 3)))
        if (scrollToBottom) {
            scroll.post { scroll.scrollTo(0, content.height) }
        }
    }

    /** 与 AgendaInputRow 像素级对齐的虚线新建占位行（同高 44dp、同 8dp 圆角、同 11dp/40dp 水平起排）。 */
    private fun dashedQuickAddRow(): LinearLayout {
        val hintColor = if (dark) 0xff94a3b8.toInt() else 0xff6b7280.toInt()
        return row().apply {
            setPadding(dp(11f), 0, dp(10f), 0)
            background = GradientDrawable().apply {
                cornerRadius = dp(8f).toFloat()
                setColor(if (dark) 0xff252d3b.toInt() else 0xffffffff.toInt())
                setStroke(
                    dp(1.2f),
                    if (dark) 0xff7b8ba6.toInt() else 0xffbdc6d3.toInt(),
                    dp(4.5f).toFloat(),
                    dp(3.5f).toFloat(),
                )
            }
            addView(icon("event", 18, hintColor), dp(18f), dp(18f))
            gap(11)
            flex(label(if (selected == null) "新建节点" else "点击写下安排…", 14, hintColor).apply {
                textSize = 14.5f
            })
            setOnClickListener { activateInline(if (selected == null) "node" else "event") }
        }
    }

    private fun draftKeyFor(action: String): String =
        if (action == "event") "event:${data["date"]}:${data["key"]}" else action

    private fun requestKeyboard(input: EditText) {
        val panel = root ?: return
        clearFocusListener()
        val keyboard = app.getSystemService(InputMethodManager::class.java)
        fun showNow() {
            input.post {
                if (!input.isAttachedToWindow || !input.hasWindowFocus() || activeEditor?.input !== input) return@post
                input.requestFocus()
                if (Build.VERSION.SDK_INT >= 30) {
                    val controller = input.windowInsetsController
                    if (controller != null) {
                        controller.show(WindowInsets.Type.ime())
                    } else {
                        keyboard?.showSoftInput(input, InputMethodManager.SHOW_IMPLICIT)
                    }
                } else {
                    keyboard?.showSoftInput(input, InputMethodManager.SHOW_IMPLICIT)
                }
            }
        }
        input.requestFocus()
        if (input.hasWindowFocus()) {
            showNow()
        } else {
            val listener = object : ViewTreeObserver.OnWindowFocusChangeListener {
                override fun onWindowFocusChanged(hasFocus: Boolean) {
                    if (!hasFocus) return
                    clearFocusListener()
                    showNow()
                }
            }
            focusListener = listener
            panel.viewTreeObserver.addOnWindowFocusChangeListener(listener)
        }
    }

    private fun createInlineEditor(action: String): AgendaInputRow {
        val draftKey = draftKeyFor(action)
        val hint = when (action) {
            "node" -> "节点名称"
            "event" -> "写下安排…"
            else -> "写下想法…"
        }
        val confirm = if (action == "idea") "保存" else "添加"
        lateinit var editor: AgendaInputRow
        fun bindKeepDraft() {
            keepDraft = {
                val raw = editor.input.text.toString()
                if (raw.isBlank()) drafts.remove(draftKey) else drafts[draftKey] = raw
            }
        }
        fun submit() {
            if (saving) return
            val text = editor.input.text.toString().trim()
            if (text.isEmpty()) {
                deactivateInline(saveDraft = false)
                return
            }
            saving = true
            editor.input.isEnabled = false
            keepDraft = null
            drafts.remove(draftKey)
            request(action, mapOf("text" to text, "key" to data["key"], "date" to data["date"]), {
                saving = false
                if (activeEditor === editor) {
                    editor.input.isEnabled = true
                    bindKeepDraft()
                    editor.input.requestFocus()
                }
                toast("保存失败，请检查日期和节点")
            }) {
                saving = false
                if (it is String) manual = it
                if (action == "idea") toast("已存入文件栏 · 想法")
                inlineAction = null
                choosing = false
                activeEditor = null
                clearFocusListener()
                hideKeyboard()
                scrollTaskListToBottom = (action == "event")
                refresh()
            }
        }
        editor = AgendaInputRow(app, dark, hint, confirm, ::submit)
        editor.isClickable = true
        editor.setOnClickListener {
            editor.input.requestFocus()
            requestKeyboard(editor.input)
        }
        val saved = drafts[draftKey].orEmpty()
        if (saved.isNotEmpty()) {
            editor.input.setText(saved)
            editor.input.setSelection(editor.input.length())
        }
        bindKeepDraft()
        if (Build.VERSION.SDK_INT >= 30) {
            var imeShown = false
            editor.setOnApplyWindowInsetsListener { _, insets ->
                val shown = insets.isVisible(WindowInsets.Type.ime())
                if (imeShown && !shown && !saving && activeEditor === editor && editor.input.text.isBlank()) {
                    deactivateInline(saveDraft = false)
                }
                imeShown = shown
                insets
            }
        }
        return editor
    }

    private fun activateInline(action: String) {
        if (saving) return
        if (inlineAction == action) {
            activeEditor?.input?.let { requestKeyboard(it) }
            return
        }
        keepDraft?.invoke()
        keepDraft = null
        root?.removeCallbacks(tick)
        inlineAction = action
        val slot = inlineSlot ?: run {
            if (choosing) choose() else render()
            return
        }
        val editor = createInlineEditor(action)
        activeEditor = editor
        slot.removeAllViews()
        slot.visibility = View.VISIBLE
        slot.addView(editor, FrameLayout.LayoutParams(-1, dp(44)))
        editor.playFocusMorph()
        syncInlineChrome?.invoke()
        layout(editing = true)
        requestKeyboard(editor.input)
    }

    private fun toggleInline(action: String) {
        if (inlineAction == action) deactivateInline(saveDraft = true)
        else activateInline(action)
    }

    private fun deactivateInline(saveDraft: Boolean) {
        if (saving || inlineAction == null) return
        val prev = inlineAction
        if (saveDraft) keepDraft?.invoke() else prev?.let { drafts.remove(draftKeyFor(it)) }
        keepDraft = null
        inlineAction = null
        activeEditor = null
        clearFocusListener()
        hideKeyboard()
        val slot = inlineSlot
        if (slot != null) {
            slot.removeAllViews()
            if (choosing) {
                slot.visibility = View.GONE
            } else {
                slot.addView(dashedQuickAddRow(), FrameLayout.LayoutParams(-1, dp(44)))
            }
        }
        syncInlineChrome?.invoke()
        layout(editing = false)
        if (!choosing) scheduleTick()
    }

    private fun render() {
        val panel = root ?: return
        choosing = false
        clearFocusListener()
        panel.removeAllViews()
        panel.removeCallbacks(tick)
        inlineSlot = null
        activeEditor = null
        syncInlineChrome = null
        val items = data["items"] as? List<*> ?: emptyList<Any>()
        val node = selected
        val title = data["title"].toString()
        panel.background = rounded(paper, 20, line)
        panel.setPadding(dp(10), dp(6), dp(10), dp(6))
        if (!expanded) {
            inlineAction = null
            val compact = row().apply {
                minimumHeight = dp(44)
                gap(2)
                badge(node)
                flex(column().apply {
                    addView(label(title, 12, node.number("accent", muted), true))
                    gap(1)
                    addView(label(items.firstOrNull()?.toString() ?: "暂无待办", 14, ink, true))
                })
                fun quickAdd() {
                    if ("date" !in data) {
                        refresh()
                        return
                    }
                    expanded = true
                    inlineAction = if (node == null) "node" else "event"
                    render()
                }
                shortcut("event", if (node == null) "新建节点" else "新建日程", true) { quickAdd() }
                control("down", "展开日程列表") {
                    expanded = true
                    inlineAction = null
                    refresh()
                }
                setOnClickListener { quickAdd() }
            }
            draggable(compact)
            panel.addView(compact)
            layout(editing = false)
            scheduleTick()
            return
        }

        val heading = row().apply {
            minimumHeight = dp(42)
            gap(3)
            badge(node)
            val range = node?.get("range") as? String
            val text = column().apply {
                addView(row().apply {
                    addView(label(title, 16, ink, true).apply { maxWidth = dp(76) })
                    addView(icon("down", 17))
                })
                if (range != null) addView(label(range, 11, muted))
            }
            flex(text)
            setOnClickListener { choose() }
        }
        draggable(heading)
        panel.addView(row().apply {
            flex(heading)
            if (manual != null) control("now", "回到此刻") {
                resetInlineState(saveDraft = true)
                manual = null
                refresh()
            }
            control("collapse", "收起") { minimize() }
            control("close", "暂时关闭") { hide() }
        })
        val ids = (data["itemIds"] as? List<*>)?.filterIsInstance<String>().orEmpty()
        val shouldScrollBottom = scrollTaskListToBottom
        scrollTaskListToBottom = false
        if (items.isNotEmpty() && ids.size == items.size) {
            panel.gap(3)
            panel.listOfRows(items.mapIndexed { index, item ->
                row().apply {
                    minimumHeight = dp(44)
                    background = rounded(node.number("fill", surface), 8)
                    setPadding(dp(11f), 0, dp(8f), 0)
                    addView(icon("pending", 18, node.number("accent", blue)), dp(18f), dp(18f))
                    gap(11)
                    flex(label(item.toString(), 14, node.number("ink", ink)).apply {
                        maxLines = 3
                        setPadding(0, dp(6), 0, dp(6))
                    })
                    contentDescription = "完成 $item"
                    setOnClickListener { complete(listOf(ids[index])) }
                }
            }, scrollToBottom = shouldScrollBottom)
        }
        panel.gap(6)
        val slot = FrameLayout(app)
        inlineSlot = slot
        val currentInline = inlineAction
        val initialEditor = if (currentInline != null) {
            createInlineEditor(currentInline).also {
                activeEditor = it
                slot.addView(it, FrameLayout.LayoutParams(-1, dp(44)))
            }
        } else {
            slot.addView(dashedQuickAddRow(), FrameLayout.LayoutParams(-1, dp(44)))
            null
        }
        panel.addView(slot, LinearLayout.LayoutParams(-1, dp(44)))
        panel.gap(3)
        lateinit var nodeGlyph: TextView
        lateinit var ideaGlyph: TextView
        panel.addView(row().apply {
            if (ids.isEmpty()) {
                gap(4)
                flex(label("暂无待办", 12, muted))
            } else {
                flex(row().apply {
                    minimumHeight = dp(40)
                    gap(6)
                    addView(icon("checked", 17, blue))
                    gap(5)
                    flex(label("完成节点", 13, blue, true))
                    contentDescription = "完成节点，共 ${ids.size} 项"
                    setOnClickListener { complete(ids) }
                })
            }
            nodeGlyph = shortcut("node", "新建节点", inlineAction == "node") { toggleInline("node") }
            ideaGlyph = shortcut("idea", "记想法", inlineAction == "idea") { toggleInline("idea") }
        })
        fun styleShortcut(glyph: TextView, active: Boolean) {
            glyph.setTextColor(if (active) blue else ink)
            glyph.background = rounded(if (active) pale else surface, 11, if (active) null else line)
        }
        syncInlineChrome = {
            styleShortcut(nodeGlyph, inlineAction == "node")
            styleShortcut(ideaGlyph, inlineAction == "idea")
        }
        if (initialEditor != null) {
            initialEditor.playFocusMorph()
            layout(editing = true)
            requestKeyboard(initialEditor.input)
        } else {
            layout(editing = false)
            scheduleTick()
        }
    }

    private fun complete(ids: List<String>) {
        val key = data["key"] ?: return
        resetInlineState(saveDraft = true)
        request("complete", mapOf("date" to data["date"], "key" to key, "ids" to ids), {
            toast("节点已变化，请重试")
            refresh()
        }) {
            manual = key.toString()
            refresh()
        }
    }

    private fun choose() {
        val panel = root ?: return
        resetInlineState(saveDraft = true)
        choosing = true
        generation++
        panel.removeCallbacks(tick)
        panel.removeAllViews()
        lateinit var nodeControl: TextView
        panel.addView(row().apply {
            gap(5)
            flex(label("节点面板", 15, ink, true).also { draggable(it) })
            control("now", "回到此刻") {
                resetInlineState(saveDraft = true)
                choosing = false
                manual = null
                refresh()
            }
            nodeControl = control("node", "新建节点") { toggleInline("node") }
            control("close", "关闭") {
                resetInlineState(saveDraft = true)
                choosing = false
                refresh()
            }
        })
        panel.gap(3)
        panel.listOfRows(nodes.map { node ->
            val key = node["key"]
            val active = key == data["key"]
            val accent = node.number("accent", blue)
            row().apply {
                minimumHeight = dp(46)
                background = rounded(node.number("fill", surface), 14, if (active) accent else null)
                gap(10)
                badge(node)
                flex(label(node["title"].toString(), 14, node.number("ink", ink), true))
                if (active) addView(icon("checked", 17, accent))
                gap(11)
                setOnClickListener {
                    resetInlineState(saveDraft = true)
                    choosing = false
                    manual = key.toString()
                    refresh()
                }
            }
        })
        val slot = FrameLayout(app).apply { visibility = View.GONE }
        inlineSlot = slot
        panel.addView(slot, LinearLayout.LayoutParams(-1, dp(44)).apply { topMargin = dp(6) })
        panel.gap(4)
        syncInlineChrome = {
            nodeControl.setTextColor(if (inlineAction == "node") blue else muted)
        }
        layout(editing = false)
    }

    private fun toast(message: String) = Toast.makeText(app, message, Toast.LENGTH_SHORT).show()
}
