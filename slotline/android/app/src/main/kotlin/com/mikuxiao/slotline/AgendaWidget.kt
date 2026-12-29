package com.mikuxiao.slotline

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import java.time.LocalDate
import kotlin.math.roundToInt

class AgendaWidget : AppWidgetProvider() {
    companion object {
        const val STORE = "agenda_widget"
        const val REFRESH = "com.mikuxiao.slotline.widget.REFRESH"
        const val COMPLETE_ITEM = "com.mikuxiao.slotline.widget.COMPLETE_ITEM"
        private const val CHOOSE = "com.mikuxiao.slotline.widget.CHOOSE"
        private const val SWITCH = "com.mikuxiao.slotline.widget.SWITCH"
        private const val NOOP = "com.mikuxiao.slotline.widget.NOOP"

        fun isDark(context: Context): Boolean =
            context.getSharedPreferences(STORE, Context.MODE_PRIVATE).getBoolean("dark", false)

        fun pin(context: Context): Boolean {
            val manager = AppWidgetManager.getInstance(context)
            return manager.isRequestPinAppWidgetSupported &&
                manager.requestPinAppWidget(ComponentName(context, AgendaWidget::class.java), null, null)
        }

        /** 从二级面板跳转组件设置后自动恢复为一级界面，返回桌面即可直接预览新样式。 */
        fun exitChoosing(context: Context, widgetId: Int) {
            val cache = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
            if (!cache.getBoolean("choosing$widgetId", false)) return
            cache.edit().remove("choosing$widgetId").commit()
            val manager = AppWidgetManager.getInstance(context)
            AgendaWidget().onUpdate(context, manager, intArrayOf(widgetId))
            @Suppress("DEPRECATION")
            if (cache.getBoolean("titles", true)) {
                manager.notifyAppWidgetViewDataChanged(intArrayOf(widgetId), R.id.agenda_task_list)
            }
        }

        fun publish(context: Context, data: Map<*, *>) {
            val cache = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, AgendaWidget::class.java))
            val newKey = data["key"] as? String
            val newDate = data["date"] as? String ?: ""
            val keyChanged = cache.getString("key", null) != newKey || cache.getString("date", null) != newDate
            val rows = JSONArray(data["rows"] as? List<*> ?: emptyList<Any>()).toString()
            val nodes = JSONArray(data["nodes"] as? List<*> ?: emptyList<Any>()).toString()
            val edit = cache.edit()
            if (keyChanged) {
                ids.forEach { edit.remove("choosing$it") }
            }
            // 使用 commit 保证 ListView 工厂随后的 onDataSetChanged 读到最新主题与数据，杜绝浅深色串色缓存。
            edit
                .putString("date", newDate)
                .putString("heading", data["heading"] as? String ?: "今日安排")
                .putString("range", data["range"] as? String ?: "")
                .putString("key", newKey)
                .putBoolean("isPeriod", data["isPeriod"] != false)
                .putInt("count", (data["count"] as? Number)?.toInt() ?: 0)
                .putInt("icon", (data["icon"] as? Number)?.toInt() ?: 0)
                .putInt("badge", (data["badge"] as? Number)?.toInt() ?: 0xffe8f0fe.toInt())
                .putInt("accent", (data["accent"] as? Number)?.toInt() ?: 0xff1a73e8.toInt())
                .putBoolean("manual", data["manual"] == true)
                .putBoolean("titles", data["titles"] != false)
                .putBoolean("dark", data["dark"] == true)
                .putString("summary", data["summary"] as? String ?: "")
                .putString("rows", rows)
                .putString("nodes", nodes)
                .commit()

            if (ids.isNotEmpty()) {
                AgendaWidget().onUpdate(context, manager, ids)
                val primaryTaskIds = ids.filter { !cache.getBoolean("choosing$it", false) }.toIntArray()
                val secondaryNodeIds = ids.filter { cache.getBoolean("choosing$it", false) }.toIntArray()
                @Suppress("DEPRECATION")
                if (primaryTaskIds.isNotEmpty() && data["titles"] != false && (data["rows"] as? List<*>)?.isNotEmpty() == true) {
                    manager.notifyAppWidgetViewDataChanged(primaryTaskIds, R.id.agenda_task_list)
                }
                @Suppress("DEPRECATION")
                if (secondaryNodeIds.isNotEmpty()) {
                    manager.notifyAppWidgetViewDataChanged(secondaryNodeIds, R.id.agenda_node_list)
                }
            }
        }

        internal fun drawBadge(
            context: Context,
            iconCode: Int,
            badgeColor: Int,
            accentColor: Int,
        ): Bitmap? {
            if (iconCode == 0) return null
            val density = context.resources.displayMetrics.density
            val side = (32 * density).roundToInt().coerceAtLeast(1)
            val center = side / 2f
            val bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.color = badgeColor
            canvas.drawCircle(center, center, center, paint)
            paint.color = accentColor
            paint.typeface = Typeface.createFromAsset(
                context.assets,
                "flutter_assets/fonts/MaterialIcons-Regular.otf"
            )
            paint.textSize = 18 * density
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText(
                String(Character.toChars(iconCode)),
                center,
                center - (paint.ascent() + paint.descent()) / 2f,
                paint
            )
            return bitmap
        }

        /** 绘制高对比圆角文字胶囊（避免 RemoteViews 单子项 FrameLayout 下 shape 塌缩为 1px）。 */
        internal fun drawPillBadge(
            context: Context,
            text: String,
            bgColor: Int,
            textColor: Int,
        ): Bitmap {
            val dm = context.resources.displayMetrics
            val density = dm.density
            val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = textColor
                textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 10f, dm)
                typeface = Typeface.DEFAULT_BOLD
                textAlign = Paint.Align.CENTER
            }
            val fm = textPaint.fontMetrics
            val textW = textPaint.measureText(text)
            val textH = fm.descent - fm.ascent
            val padH = 6f * density
            val padV = 3f * density
            val width = (textW + padH * 2f).roundToInt().coerceAtLeast(1)
            val height = (textH + padV * 2f).roundToInt().coerceAtLeast(1)
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = bgColor }
            val radius = 5f * density
            canvas.drawRoundRect(
                RectF(0f, 0f, width.toFloat(), height.toFloat()),
                radius,
                radius,
                bgPaint
            )
            val baseline = height / 2f - (fm.ascent + fm.descent) / 2f
            canvas.drawText(text, width / 2f, baseline, textPaint)
            return bitmap
        }
    }

    private fun computeSpacerHeightDp(
        context: Context,
        manager: AppWidgetManager,
        widgetId: Int,
        rows: JSONArray,
    ): Int {
        val options = manager.getAppWidgetOptions(widgetId)
        val isLandscape =
            context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        val minH = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0)
        val maxH = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
        val widgetH = if (isLandscape) {
            if (minH > 0) minH else maxH
        } else {
            if (maxH > 0) maxH else minH
        }
        if (widgetH <= 0) return 0
        // 面板上下内边距(14) + 顶栏(44) + 列表顶距(4) + 轻量化底栏(36) = 98dp
        val listAvailable = (widgetH - 98).coerceAtLeast(0)
        var tasksDp = 0
        for (i in 0 until rows.length()) {
            val display = rows.optJSONObject(i)?.optString("display").orEmpty()
            tasksDp += if (display.length > 16) 58 else 42
        }
        // rows.length() 个 5dp 分隔线 + 尾虚线新建行(42dp) + 尾分隔线(5dp) + 安全余量(8dp)
        val usedDp = tasksDp + rows.length() * 5 + 42 + 5 + 8
        return (listAvailable - usedDp).coerceAtLeast(0)
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            NOOP -> return
            CHOOSE -> {
                val widgetId = intent.getIntExtra("widget", AppWidgetManager.INVALID_APPWIDGET_ID)
                if (widgetId == AppWidgetManager.INVALID_APPWIDGET_ID) return
                val cache = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
                val next = !cache.getBoolean("choosing$widgetId", false)
                cache.edit().putBoolean("choosing$widgetId", next).commit()
                val manager = AppWidgetManager.getInstance(context)
                onUpdate(context, manager, intArrayOf(widgetId))
                @Suppress("DEPRECATION")
                if (next) {
                    manager.notifyAppWidgetViewDataChanged(intArrayOf(widgetId), R.id.agenda_node_list)
                } else if (cache.getBoolean("titles", true)) {
                    manager.notifyAppWidgetViewDataChanged(intArrayOf(widgetId), R.id.agenda_task_list)
                }
                return
            }
        }

        val action = intent.action
        val isAutoUpdate = action == AppWidgetManager.ACTION_APPWIDGET_UPDATE
        val isHandledAsync = action in setOf(REFRESH, COMPLETE_ITEM, SWITCH)
        if (!isHandledAsync) {
            super.onReceive(context, intent)
            if (!isAutoUpdate) return
        }

        val widgetId = intent.getIntExtra("widget", AppWidgetManager.INVALID_APPWIDGET_ID)
        if (action == SWITCH && widgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
            context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
                .edit()
                .remove("choosing$widgetId")
                .commit()
            onUpdate(context, AppWidgetManager.getInstance(context), intArrayOf(widgetId))
        }

        val pending = goAsync()
        val handler = Handler(Looper.getMainLooper())
        var done = false

        fun finishWithFeedback(message: String? = null) {
            if (done) return
            done = true
            handler.removeCallbacksAndMessages(null)
            if (isAutoUpdate || message == null) {
                pending.finish()
                return
            }
            try {
                val manager = AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(ComponentName(context, AgendaWidget::class.java))
                val cache = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
                val primaryIds = ids.filter { !cache.getBoolean("choosing$it", false) }.toIntArray()
                if (primaryIds.isNotEmpty()) {
                    val status = RemoteViews(context.packageName, R.layout.agenda_widget)
                    status.setTextViewText(R.id.agenda_range, message)
                    status.setViewVisibility(R.id.agenda_range, View.VISIBLE)
                    manager.partiallyUpdateAppWidget(primaryIds, status)
                    handler.postDelayed({ onUpdate(context, manager, primaryIds) }, 1500)
                }
            } finally {
                pending.finish()
            }
        }

        handler.postDelayed({ finishWithFeedback("刷新超时，请重试") }, 8000)

        WidgetRuntime.use(context) {
            if (done) return@use
            val method = if (action == SWITCH) "switchNode" else "refresh"
            val args = mapOf(
                "id" to if (action == COMPLETE_ITEM) intent.getStringExtra("id") else null,
                "date" to intent.getStringExtra("date"),
                "key" to intent.getStringExtra(if (action == SWITCH) "selection" else "key"),
            )
            WidgetRuntime.channel.invokeMethod(method, args, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    val feedback = when {
                        isAutoUpdate || action == SWITCH -> null
                        action == COMPLETE_ITEM -> if (result == true) "已完成" else "待办已变化，已刷新"
                        result != true -> "待办已变化，已刷新"
                        else -> "已刷新"
                    }
                    finishWithFeedback(feedback)
                }

                override fun error(code: String, message: String?, details: Any?) {
                    finishWithFeedback("刷新失败，请重试")
                }

                override fun notImplemented() = finishWithFeedback("刷新失败，请重试")
            })
        }
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        val editor = context.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit()
        ids.forEach {
            editor.remove("choosing$it")
            editor.remove("spacer$it")
        }
        editor.apply()
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        options: Bundle,
    ) {
        onUpdate(context, manager, intArrayOf(id))
        val cache = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        if (!cache.getBoolean("choosing$id", false) && cache.getBoolean("titles", true)) {
            @Suppress("DEPRECATION")
            manager.notifyAppWidgetViewDataChanged(intArrayOf(id), R.id.agenda_task_list)
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val cache = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val today = cache.contains("icon") && cache.getString("date", "") == LocalDate.now().toString()
        val dark = cache.getBoolean("dark", false)
        val titles = cache.getBoolean("titles", true)
        val date = cache.getString("date", "").orEmpty()
        val key = if (today) cache.getString("key", null) else null
        val isPeriod = cache.getBoolean("isPeriod", true)
        val heading = if (today) cache.getString("heading", "今日安排").orEmpty() else "今日安排"
        val range = if (today) cache.getString("range", "").orEmpty() else ""
        val summary = if (today) cache.getString("summary", "").orEmpty() else ""
        val count = if (today) cache.getInt("count", 0) else 0
        val rows = if (today && titles) {
            runCatching { JSONArray(cache.getString("rows", "[]")) }.getOrElse { JSONArray() }
        } else {
            JSONArray()
        }
        val accent = cache.getInt("accent", if (dark) 0xff7cb8ff.toInt() else 0xff1a73e8.toInt())
        val badgeColor = cache.getInt("badge", if (dark) 0xff2a3c55.toInt() else 0xffe8f0fe.toInt())
        val iconCode = cache.getInt("icon", 0)
        val badgeBitmap = if (today) drawBadge(context, iconCode, badgeColor, accent) else null

        val ink = if (dark) 0xfff8fafc.toInt() else 0xff1f2937.toInt()
        val muted = if (dark) 0xffcbd5e1.toInt() else 0xff6b7280.toInt()
        val blue = if (dark) 0xff7cb8ff.toInt() else 0xff174ea6.toInt()
        val paperRes = if (dark) R.drawable.agenda_night else R.drawable.agenda_paper
        val dashedRes = if (dark) R.drawable.agenda_night_action else R.drawable.agenda_action
        val shortcutRes = if (dark) R.drawable.agenda_shortcut_dark else R.drawable.agenda_shortcut_light
        val themeTag = if (dark) "dark" else "light"

        var visibleTaskCount = 0
        for (i in 0 until rows.length()) {
            if (rows.optJSONObject(i)?.optString("id").orEmpty().isNotEmpty()) {
                visibleTaskCount++
            }
        }
        val hasVisibleTasks = visibleTaskCount > 0

        val mutableFlag = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val immutableFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val mutableFlags = PendingIntent.FLAG_UPDATE_CURRENT or mutableFlag

        for (widgetId in ids) {
            val choosing = cache.getBoolean("choosing$widgetId", false)
            val views = RemoteViews(context.packageName, R.layout.agenda_widget)

            fun broadcastPending(
                action: String,
                token: String = "",
                configure: (Intent.() -> Unit)? = null,
            ): PendingIntent {
                val uri = Uri.Builder().scheme("slotline").authority("broadcast")
                    .appendPath(widgetId.toString()).appendPath(action).appendPath(token).build()
                val intent = Intent(context, AgendaWidget::class.java)
                    .setAction(action)
                    .setData(uri)
                    .putExtra("widget", widgetId)
                    .putExtra("date", date)
                    .putExtra("key", key)
                configure?.invoke(intent)
                val slot = when (action) {
                    NOOP -> 10
                    CHOOSE -> if (token == "back") 11 else 12
                    REFRESH -> 13
                    SWITCH -> if (token == "now") 14 else 15
                    else -> 16
                }
                return PendingIntent.getBroadcast(context, widgetId * 32 + slot, intent, immutableFlags)
            }

            fun inputPending(
                mode: String,
                fromSpacer: Boolean = false,
                spacerGapDp: Int = 0,
            ): PendingIntent {
                val uri = Uri.Builder().scheme("slotline").authority("input")
                    .appendPath(widgetId.toString())
                    .appendPath(mode)
                    .appendPath(if (fromSpacer) "spacer" else "direct")
                    .appendPath(date)
                    .appendPath(key.orEmpty())
                    .build()
                val intent = Intent(context, WidgetInputActivity::class.java)
                    .setAction("com.mikuxiao.slotline.widget.INPUT_$mode")
                    .setData(uri)
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TASK or
                            Intent.FLAG_ACTIVITY_NO_ANIMATION
                    )
                    .putExtra("widget", widgetId)
                    .putExtra("mode", mode)
                    .putExtra("date", date)
                    .putExtra("key", key)
                    .putExtra("nodeTitle", heading)
                    .putExtra("isPeriod", isPeriod)
                    .putExtra("fromSpacer", fromSpacer)
                    .putExtra("spacerGapDp", spacerGapDp)
                val slot = when {
                    mode == WidgetInputActivity.MODE_ADD && fromSpacer -> 2
                    mode == WidgetInputActivity.MODE_ADD -> 1
                    mode == WidgetInputActivity.MODE_IDEA -> 3
                    mode == WidgetInputActivity.MODE_NODE -> 4
                    else -> 5
                }
                return PendingIntent.getActivity(context, widgetId * 32 + slot, intent, mutableFlags)
            }

            fun appRoutePending(route: String): PendingIntent {
                val slug = route.trimStart('/').ifEmpty { "home" }
                val uri = Uri.Builder().scheme("slotline").authority("open")
                    .appendPath(widgetId.toString()).appendPath(slug).build()
                val intent = Intent(context, MainActivity::class.java)
                    .setAction("com.mikuxiao.slotline.widget.OPEN_APP")
                    .setData(uri)
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP
                    )
                    .putExtra(MainActivity.EXTRA_OPEN_ROUTE, route)
                    .putExtra("widget", widgetId)
                val slot = if (route == "/desktop-widget") 21 else 20
                return PendingIntent.getActivity(context, widgetId * 32 + slot, intent, immutableFlags)
            }

            // 拦截容器外缘点按，防止桌面启动器误拉起主应用。
            views.setInt(R.id.agenda_panel, "setBackgroundResource", paperRes)
            views.setOnClickPendingIntent(R.id.agenda_panel, broadcastPending(NOOP))

            views.setViewVisibility(R.id.agenda_primary, if (choosing) View.GONE else View.VISIBLE)
            views.setViewVisibility(R.id.agenda_secondary, if (choosing) View.VISIBLE else View.GONE)

            if (!choosing) {
                // ===== 一级界面：对标清单页的当前节点待办卡片（方案 A1） =====
                if (badgeBitmap != null) {
                    views.setImageViewBitmap(R.id.agenda_badge, badgeBitmap)
                    views.setViewVisibility(R.id.agenda_badge, View.VISIBLE)
                } else {
                    views.setViewVisibility(R.id.agenda_badge, View.GONE)
                }
                views.setTextViewText(R.id.agenda_title, heading)
                views.setTextColor(R.id.agenda_title, ink)
                views.setInt(R.id.agenda_title_chevron, "setColorFilter", muted)
                views.setTextViewText(R.id.agenda_range, range)
                views.setTextColor(R.id.agenda_range, muted)
                views.setViewVisibility(R.id.agenda_range, if (range.isEmpty()) View.GONE else View.VISIBLE)
                views.setOnClickPendingIntent(R.id.agenda_header_node, broadcastPending(CHOOSE))

                views.setInt(R.id.agenda_refresh, "setColorFilter", muted)
                views.setOnClickPendingIntent(R.id.agenda_refresh, broadcastPending(REFRESH))

                views.setInt(R.id.agenda_open_home, "setColorFilter", muted)
                views.setOnClickPendingIntent(R.id.agenda_open_home, appRoutePending("/"))

                // 有待办时由 ListView 统一承接待办卡 + 紧贴末尾的虚线新建行 + 空白点击承接区；
                // 空列表时由顶栏下方静态虚线行 + 空白占位区承接，避免拉长后虚线行掉到底部。
                views.setViewVisibility(R.id.agenda_task_list, if (hasVisibleTasks) View.VISIBLE else View.GONE)
                views.setViewVisibility(R.id.agenda_add_row, if (hasVisibleTasks) View.GONE else View.VISIBLE)
                views.setViewVisibility(R.id.agenda_empty_spacer, if (hasVisibleTasks) View.GONE else View.VISIBLE)

                if (hasVisibleTasks) {
                    val spacerDp = computeSpacerHeightDp(context, manager, widgetId, rows)
                    if (cache.getInt("spacer$widgetId", -1) != spacerDp) {
                        cache.edit().putInt("spacer$widgetId", spacerDp).commit()
                    }
                    val taskAdapter = Intent(context, AgendaWidgetListService::class.java).apply {
                        putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                        putExtra(AgendaWidgetListService.EXTRA_LIST_MODE, AgendaWidgetListService.LIST_TASKS)
                        data = Uri.parse("slotline://list/$widgetId/tasks/$themeTag")
                    }
                    @Suppress("DEPRECATION")
                    views.setRemoteAdapter(R.id.agenda_task_list, taskAdapter)
                    val taskTemplateIntent = Intent(context, WidgetInputActivity::class.java).apply {
                        action = "com.mikuxiao.slotline.widget.TASK_ITEM"
                        data = Uri.Builder().scheme("slotline").authority("task_template")
                            .appendPath(widgetId.toString()).build()
                        addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_CLEAR_TASK or
                                Intent.FLAG_ACTIVITY_NO_ANIMATION
                        )
                    }
                    val taskTemplate = PendingIntent.getActivity(
                        context,
                        widgetId * 32 + 24,
                        taskTemplateIntent,
                        mutableFlags
                    )
                    views.setPendingIntentTemplate(R.id.agenda_task_list, taskTemplate)
                } else {
                    views.setInt(R.id.agenda_add_row, "setBackgroundResource", dashedRes)
                    views.setInt(R.id.agenda_add_plus, "setColorFilter", muted)
                    val addHint = when {
                        !today -> "点击刷新同步今日日程"
                        key == null -> "新建节点"
                        isPeriod -> "点击写下${heading}安排…"
                        else -> "在「${heading}」添加动作…"
                    }
                    views.setTextViewText(R.id.agenda_add_hint, addHint)
                    views.setTextColor(R.id.agenda_add_hint, muted)
                    views.setOnClickPendingIntent(
                        R.id.agenda_add_row,
                        if (today) inputPending(WidgetInputActivity.MODE_ADD) else broadcastPending(REFRESH)
                    )
                    views.setOnClickPendingIntent(
                        R.id.agenda_empty_spacer,
                        if (today) {
                            inputPending(WidgetInputActivity.MODE_ADD, fromSpacer = true, spacerGapDp = 0)
                        } else {
                            broadcastPending(REFRESH)
                        }
                    )
                }

                // 轻量化底栏：已移除「完成节点」，有待办时左侧留白，右侧保留「记想法」
                val footerText = when {
                    hasVisibleTasks -> ""
                    !today -> "待同步"
                    !titles && count > 0 -> summary.ifEmpty { "$count 项待办" }
                    count > 0 -> "$count 项待办"
                    else -> "暂无待办"
                }
                views.setTextViewText(R.id.agenda_footer_hint, footerText)
                views.setTextColor(R.id.agenda_footer_hint, muted)

                views.setInt(R.id.agenda_idea_icon, "setColorFilter", ink)
                views.setInt(R.id.agenda_idea_icon, "setBackgroundResource", shortcutRes)
                views.setOnClickPendingIntent(R.id.agenda_btn_idea, inputPending(WidgetInputActivity.MODE_IDEA))
            } else {
                // ===== 二级界面：节点面板（回到此刻 + 新建节点 + 组件设置 + 返回） =====
                views.setTextColor(R.id.agenda_secondary_title, ink)
                views.setInt(R.id.agenda_btn_now, "setColorFilter", blue)
                views.setOnClickPendingIntent(
                    R.id.agenda_btn_now,
                    broadcastPending(SWITCH, "now")
                )
                views.setInt(R.id.agenda_btn_node, "setColorFilter", ink)
                views.setOnClickPendingIntent(
                    R.id.agenda_btn_node,
                    inputPending(WidgetInputActivity.MODE_NODE)
                )
                views.setInt(R.id.agenda_btn_settings, "setColorFilter", muted)
                views.setOnClickPendingIntent(
                    R.id.agenda_btn_settings,
                    appRoutePending("/desktop-widget")
                )
                views.setInt(R.id.agenda_btn_back, "setColorFilter", muted)
                views.setOnClickPendingIntent(R.id.agenda_btn_back, broadcastPending(CHOOSE, "back"))

                val nodeAdapter = Intent(context, AgendaWidgetListService::class.java).apply {
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                    putExtra(AgendaWidgetListService.EXTRA_LIST_MODE, AgendaWidgetListService.LIST_NODES)
                    data = Uri.parse("slotline://list/$widgetId/nodes/$themeTag")
                }
                @Suppress("DEPRECATION")
                views.setRemoteAdapter(R.id.agenda_node_list, nodeAdapter)
                val nodeTemplateIntent = Intent(context, AgendaWidget::class.java).apply {
                    action = SWITCH
                    data = Uri.Builder().scheme("slotline").authority("node_template")
                        .appendPath(widgetId.toString()).build()
                    putExtra("widget", widgetId)
                    putExtra("date", date)
                }
                val nodeTemplate = PendingIntent.getBroadcast(
                    context,
                    widgetId * 32 + 25,
                    nodeTemplateIntent,
                    mutableFlags
                )
                views.setPendingIntentTemplate(R.id.agenda_node_list, nodeTemplate)
            }

            manager.updateAppWidget(widgetId, views)
        }
    }
}
