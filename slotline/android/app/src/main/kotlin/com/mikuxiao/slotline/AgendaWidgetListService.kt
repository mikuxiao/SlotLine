package com.mikuxiao.slotline

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import java.time.LocalDate

/** 为桌面小组件的一级待办列表（含尾部虚线新建行与空白承接区）及二级节点列表提供原生上下滚动支持。 */
class AgendaWidgetListService : RemoteViewsService() {
    companion object {
        const val EXTRA_LIST_MODE = "list_mode"
        const val LIST_TASKS = "tasks"
        const val LIST_NODES = "nodes"
    }

    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        val widgetId = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID
        )
        return when (intent.getStringExtra(EXTRA_LIST_MODE)) {
            LIST_NODES -> NodeListFactory(applicationContext)
            else -> TaskListFactory(applicationContext, widgetId)
        }
    }

    private class TaskListFactory(
        private val context: Context,
        private val widgetId: Int,
    ) : RemoteViewsFactory {
        private data class TaskRow(
            val id: String,
            val title: String,
            val display: String,
            val isNext: Boolean,
            val fill: Int,
            val border: Int,
            val ink: Int,
            val circle: Int,
            val badgeBg: Int,
            val badgeInk: Int,
        )

        private var items: List<TaskRow> = emptyList()
        private var date: String = ""
        private var key: String = ""
        private var heading: String = "今日安排"
        private var isPeriod: Boolean = true
        private var dark: Boolean = false
        private var spacerHeightDp: Int = 0
        private var showSpacer: Boolean = false

        override fun onCreate() {}

        override fun onDataSetChanged() {
            val cache = context.getSharedPreferences(AgendaWidget.STORE, Context.MODE_PRIVATE)
            val today = cache.getString("date", "") == LocalDate.now().toString()
            dark = cache.getBoolean("dark", false)
            date = cache.getString("date", "").orEmpty()
            key = cache.getString("key", "").orEmpty()
            heading = cache.getString("heading", "今日安排").orEmpty()
            isPeriod = cache.getBoolean("isPeriod", true)
            spacerHeightDp = if (widgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
                cache.getInt("spacer$widgetId", 0)
            } else {
                0
            }
            val titles = cache.getBoolean("titles", true)
            if (!today || !titles) {
                items = emptyList()
                showSpacer = false
                return
            }
            val defaultFill = if (dark) 0xff293140.toInt() else 0xffffffff.toInt()
            val defaultBorder = if (dark) 0xff414e63.toInt() else 0xffe6eaf0.toInt()
            val defaultInk = if (dark) 0xfff8fafc.toInt() else 0xff1f2937.toInt()
            val defaultAccent = if (dark) 0xff7cb8ff.toInt() else 0xff1a73e8.toInt()
            val defaultBadgeInk = if (dark) 0xff0f172a.toInt() else 0xffffffff.toInt()

            val array = runCatching { JSONArray(cache.getString("rows", "[]")) }
                .getOrElse { JSONArray() }
            val list = ArrayList<TaskRow>(array.length())
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val id = obj.optString("id")
                val title = obj.optString("title")
                val display = obj.optString("display", title)
                if (id.isEmpty()) continue
                list.add(
                    TaskRow(
                        id = id,
                        title = title,
                        display = display,
                        isNext = obj.optBoolean("isNext", i == 0),
                        fill = obj.optLong("fill", defaultFill.toLong()).toInt(),
                        border = obj.optLong("border", defaultBorder.toLong()).toInt(),
                        ink = obj.optLong("ink", defaultInk.toLong()).toInt(),
                        circle = obj.optLong("circle", defaultAccent.toLong()).toInt(),
                        badgeBg = obj.optLong("badgeBg", defaultAccent.toLong()).toInt(),
                        badgeInk = obj.optLong("badgeInk", defaultBadgeInk.toLong()).toInt(),
                    )
                )
            }
            items = list
            showSpacer = items.isNotEmpty() && (
                if (Build.VERSION.SDK_INT >= 31) spacerHeightDp >= 24 else spacerHeightDp >= 72
            )
        }

        override fun onDestroy() {
            items = emptyList()
            showSpacer = false
        }

        override fun getCount(): Int =
            if (items.isEmpty()) 0 else items.size + 1 + (if (showSpacer) 1 else 0)

        private fun currentAddHint(): String = when {
            key.isEmpty() -> "新建节点"
            isPeriod -> "点击写下${heading}安排…"
            else -> "在「${heading}」添加动作…"
        }

        override fun getViewAt(position: Int): RemoteViews {
            if (position == items.size) {
                // 紧贴最后一条待办正下方的清单同款虚线新建行
                val views = RemoteViews(context.packageName, R.layout.agenda_add_item)
                val muted = if (dark) 0xffcbd5e1.toInt() else 0xff6b7280.toInt()
                val dashedRes = if (dark) R.drawable.agenda_night_action else R.drawable.agenda_action
                views.setInt(R.id.agenda_list_add_row, "setBackgroundResource", dashedRes)
                views.setInt(R.id.agenda_list_add_plus, "setColorFilter", muted)
                views.setTextViewText(R.id.agenda_list_add_hint, currentAddHint())
                views.setTextColor(R.id.agenda_list_add_hint, muted)
                val addFill = Intent()
                    .putExtra("mode", WidgetInputActivity.MODE_ADD)
                    .putExtra("date", date)
                    .putExtra("key", key.ifEmpty { null })
                    .putExtra("nodeTitle", heading)
                    .putExtra("isPeriod", isPeriod)
                    .putExtra("fromSpacer", false)
                views.setOnClickFillInIntent(R.id.agenda_list_add_row, addFill)
                return views
            }

            if (position == items.size + 1 && showSpacer) {
                // 不满一屏时承接下方空白区域点击，自动在上方虚线行原位唤起输入
                val views = RemoteViews(context.packageName, R.layout.agenda_list_spacer)
                if (Build.VERSION.SDK_INT >= 31) {
                    views.setViewLayoutHeight(
                        R.id.agenda_spacer_hit,
                        spacerHeightDp.toFloat(),
                        TypedValue.COMPLEX_UNIT_DIP
                    )
                }
                val spacerFill = Intent()
                    .putExtra("mode", WidgetInputActivity.MODE_ADD)
                    .putExtra("date", date)
                    .putExtra("key", key.ifEmpty { null })
                    .putExtra("nodeTitle", heading)
                    .putExtra("isPeriod", isPeriod)
                    .putExtra("fromSpacer", true)
                    .putExtra("spacerGapDp", 5)
                views.setOnClickFillInIntent(R.id.agenda_spacer_row, spacerFill)
                return views
            }

            val views = RemoteViews(context.packageName, R.layout.agenda_task_item)
            val row = items.getOrNull(position) ?: return views
            views.setInt(R.id.task_card_fill, "setColorFilter", row.fill)
            views.setInt(R.id.task_card_border, "setColorFilter", row.border)
            views.setInt(R.id.agenda_item_check, "setColorFilter", row.circle)
            views.setContentDescription(R.id.agenda_item_check, "完成 ${row.title}")
            views.setTextViewText(R.id.agenda_item_title, row.display)
            views.setTextColor(R.id.agenda_item_title, row.ink)

            views.setViewVisibility(R.id.agenda_next_badge, if (row.isNext) View.VISIBLE else View.GONE)
            if (row.isNext) {
                val pillBitmap = AgendaWidget.drawPillBadge(
                    context = context,
                    text = context.getString(R.string.agenda_next_badge),
                    bgColor = row.badgeBg,
                    textColor = row.badgeInk,
                )
                views.setImageViewBitmap(R.id.agenda_next_badge, pillBitmap)
            }

            // 点圆圈完成单项（零闪烁无键盘转发广播）
            val completeFill = Intent()
                .putExtra("mode", WidgetInputActivity.MODE_COMPLETE)
                .putExtra("itemId", row.id)
                .putExtra("date", date)
                .putExtra("key", key)
            views.setOnClickFillInIntent(R.id.agenda_item_check, completeFill)

            // 点标题及右侧徽章整区原位修改标题（sourceBounds 与卡片右缘严丝合缝对齐）
            val editFill = Intent()
                .putExtra("mode", WidgetInputActivity.MODE_EDIT)
                .putExtra("itemId", row.id)
                .putExtra("date", date)
                .putExtra("key", key)
            views.setOnClickFillInIntent(R.id.agenda_item_body, editFill)
            return views
        }

        override fun getLoadingView(): RemoteViews? = null
        override fun getViewTypeCount(): Int = 3
        override fun getItemId(position: Int): Long {
            if (position == items.size) {
                var h = 100003L
                h = h * 31L + (if (dark) 1L else 0L)
                h = h * 31L + currentAddHint().hashCode().toLong()
                return -1_000_000L - (h and 0x3fffffffL)
            }
            if (position == items.size + 1 && showSpacer) {
                return -1L - spacerHeightDp.coerceIn(0, 999_990).toLong()
            }
            val row = items.getOrNull(position) ?: return position.toLong()
            var h = row.id.hashCode().toLong()
            h = h * 31L + (if (dark) 1L else 0L)
            h = h * 31L + row.fill.toLong()
            h = h * 31L + (if (row.isNext) 1L else 0L)
            return h and Long.MAX_VALUE
        }

        override fun hasStableIds(): Boolean = true
    }

    private class NodeListFactory(private val context: Context) : RemoteViewsFactory {
        private data class NodeRow(
            val key: String,
            val title: String,
            val range: String,
            val icon: Int,
            val badge: Int,
            val accent: Int,
            val fill: Int,
            val border: Int,
            val ink: Int,
            val count: Int,
            val active: Boolean,
        )

        private var items: List<NodeRow> = emptyList()
        private var dark: Boolean = false

        override fun onCreate() {}

        override fun onDataSetChanged() {
            val cache = context.getSharedPreferences(AgendaWidget.STORE, Context.MODE_PRIVATE)
            val today = cache.getString("date", "") == LocalDate.now().toString()
            dark = cache.getBoolean("dark", false)
            if (!today) {
                items = emptyList()
                return
            }
            val defaultFill = if (dark) 0xff293140.toInt() else 0xffe6f4fe.toInt()
            val defaultBorder = if (dark) 0xff46546b.toInt() else 0xffd2e3fc.toInt()
            val defaultInk = if (dark) 0xfff8fafc.toInt() else 0xff1f2937.toInt()

            val array = runCatching { JSONArray(cache.getString("nodes", "[]")) }
                .getOrElse { JSONArray() }
            val list = ArrayList<NodeRow>(array.length())
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val key = obj.optString("key")
                if (key.isEmpty()) continue
                list.add(
                    NodeRow(
                        key = key,
                        title = obj.optString("title"),
                        range = obj.optString("range"),
                        icon = obj.optInt("icon", 0),
                        badge = obj.optLong("badge", 0xffe8f0feL).toInt(),
                        accent = obj.optLong("accent", 0xff1a73e8L).toInt(),
                        fill = obj.optLong("fill", defaultFill.toLong()).toInt(),
                        border = obj.optLong("border", defaultBorder.toLong()).toInt(),
                        ink = obj.optLong("ink", defaultInk.toLong()).toInt(),
                        count = obj.optInt("count", 0),
                        active = obj.optBoolean("active", false),
                    )
                )
            }
            items = list
        }

        override fun onDestroy() {
            items = emptyList()
        }

        override fun getCount(): Int = items.size

        override fun getViewAt(position: Int): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.agenda_node_item)
            val node = items.getOrNull(position) ?: return views
            val subColor = if (dark) 0xffcbd5e1.toInt() else 0xff4b5563.toInt()

            views.setInt(R.id.node_card_fill, "setColorFilter", node.fill)
            views.setInt(R.id.node_card_border, "setColorFilter", node.border)

            val badgeBitmap = AgendaWidget.drawBadge(context, node.icon, node.badge, node.accent)
            if (badgeBitmap != null) {
                views.setImageViewBitmap(R.id.node_badge, badgeBitmap)
                views.setViewVisibility(R.id.node_badge, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.node_badge, View.GONE)
            }
            views.setTextViewText(R.id.node_title, node.title)
            views.setTextColor(R.id.node_title, node.ink)
            views.setTextViewText(R.id.node_range, node.range)
            views.setTextColor(R.id.node_range, subColor)
            views.setViewVisibility(R.id.node_range, if (node.range.isEmpty()) View.GONE else View.VISIBLE)
            views.setTextViewText(R.id.node_count, if (node.count > 0) "${node.count} 项" else "")
            views.setTextColor(R.id.node_count, subColor)
            views.setViewVisibility(R.id.node_active_check, if (node.active) View.VISIBLE else View.GONE)
            views.setInt(R.id.node_active_check, "setColorFilter", node.accent)

            val fill = Intent().putExtra("selection", node.key)
            views.setOnClickFillInIntent(R.id.agenda_node_row, fill)
            return views
        }

        override fun getLoadingView(): RemoteViews? = null
        override fun getViewTypeCount(): Int = 1
        override fun getItemId(position: Int): Long {
            val node = items.getOrNull(position) ?: return position.toLong()
            var h = node.key.hashCode().toLong()
            h = h * 31L + (if (dark) 1L else 0L)
            h = h * 31L + node.fill.toLong()
            h = h * 31L + (if (node.active) 1L else 0L)
            return h
        }

        override fun hasStableIds(): Boolean = true
    }
}
