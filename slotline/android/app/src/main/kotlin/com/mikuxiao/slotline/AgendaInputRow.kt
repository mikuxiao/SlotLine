package com.mikuxiao.slotline

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.animation.DecelerateInterpolator
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.roundToInt

/**
 * 与清单页 `_buildQuickAddRow` 激活态 1:1 对齐的单行输入控件：
 * - 零阴影纯平、8dp 圆角、1.5dp 主色实线描边
 * - 左侧 11dp 处 18dp 主色空心圆、40dp 处起排输入文字（与虚线行 `+` 与文案零像素水平偏移）
 * - 右侧 8dp 圆角紧凑确认按钮（空态浅蓝底蓝字，输入后实心主色底白字）
 */
internal class AgendaInputRow(
    context: Context,
    dark: Boolean,
    hint: String,
    confirm: String = "添加",
    submit: () -> Unit,
) : LinearLayout(context) {
    private fun dp(n: Float) = (resources.displayMetrics.density * n).roundToInt()
    private val accent = if (dark) 0xff6aa9e8.toInt() else 0xff1a73e8.toInt()
    private val paper = if (dark) 0xff252d3b.toInt() else 0xffffffff.toInt()
    private val buttonInactiveFill = if (dark) 0xff283b54.toInt() else 0xffe8f0fe.toInt()
    private val buttonInactiveText = if (dark) 0xffcde4ff.toInt() else accent
    private val buttonActiveText = 0xffffffff.toInt()

    val input = EditText(context)
    private val circleView: View
    private val confirmButton: TextView

    init {
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(11f), 0, dp(8f), 0)
        elevation = 0f
        background = GradientDrawable().apply {
            cornerRadius = dp(8f).toFloat()
            setColor(paper)
            setStroke(dp(1.5f), accent)
        }
        circleView = View(context).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setStroke(dp(1.8f), accent)
            }
        }
        addView(circleView, dp(18f), dp(18f))

        input.apply {
            background = null
            setPadding(dp(11f), 0, dp(8f), 0)
            setSingleLine(true)
            textSize = 14.5f
            this.hint = hint
            setTextColor(if (dark) 0xfff8fafc.toInt() else 0xff1f2937.toInt())
            setHintTextColor(if (dark) 0xff94a3b8.toInt() else 0xff6b7280.toInt())
            imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            setOnEditorActionListener { _, action, event ->
                if (action == EditorInfo.IME_ACTION_DONE ||
                    (event?.keyCode == KeyEvent.KEYCODE_ENTER && event.action == KeyEvent.ACTION_UP)
                ) {
                    submit()
                    true
                } else {
                    false
                }
            }
        }
        addView(input, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

        val fill = GradientDrawable().apply { cornerRadius = dp(8f).toFloat() }
        confirmButton = TextView(context).apply {
            text = confirm
            gravity = Gravity.CENTER
            background = fill
            textSize = 12.5f
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(12f), 0, dp(12f), 0)
            setOnClickListener { submit() }
        }
        addView(confirmButton, LayoutParams(LayoutParams.WRAP_CONTENT, dp(30f)))

        fun updateButton() {
            val active = input.text.isNotBlank()
            confirmButton.isEnabled = active
            fill.setColor(if (active) accent else buttonInactiveFill)
            confirmButton.setTextColor(if (active) buttonActiveText else buttonInactiveText)
        }
        updateButton()
        input.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) = updateButton()
        })
    }

    /** 模仿清单页 AnimatedSwitcher：`+` 原位切换为空心圆，确认胶囊轻柔浮现，整框零位移零缩放。 */
    fun playFocusMorph() {
        if (!ValueAnimator.areAnimatorsEnabled()) return
        val curve = DecelerateInterpolator(2.0f)
        circleView.alpha = 0f
        circleView.scaleX = 0.72f
        circleView.scaleY = 0.72f
        circleView.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(120)
            .setInterpolator(curve)
            .start()

        confirmButton.alpha = 0f
        confirmButton.animate()
            .alpha(1f)
            .setDuration(110)
            .setInterpolator(curve)
            .start()
    }
}
