package com.mikuxiao.slotline

import android.animation.ValueAnimator
import android.app.Activity
import android.content.Context
import android.view.WindowManager
import android.view.animation.AccelerateInterpolator
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** 与主界面共用同一个 FlutterEngine 与 Riverpod/Drift 状态，支持桌面后台冷启动响应。 */
internal object WidgetRuntime {
    var engine: FlutterEngine? = null
        private set
    var activity: MainActivity? = null
    lateinit var channel: MethodChannel
        private set
    private var ready = false
    private var pendingRoute: String? = null
    private val waiting = mutableListOf<(FlutterEngine) -> Unit>()

    fun openRoute(route: String) {
        pendingRoute = route
        if (!ready || !::channel.isInitialized) return
        channel.invokeMethod("openRoute", route, object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (result == true && pendingRoute == route) {
                    pendingRoute = null
                }
            }

            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() {}
        })
    }

    fun attach(value: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        BackupPlatformBridge.attachEngine(value, appContext)
        if (engine === value) return
        engine = value
        ready = false
        channel = MethodChannel(value.dartExecutor.binaryMessenger, "slotline/widget")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    ready = true
                    result.success(null)
                    waiting.toList().also { waiting.clear() }.forEach { it(value) }
                }
                "consumePendingRoute" -> {
                    val route = pendingRoute
                    pendingRoute = null
                    result.success(route)
                }
                "publish" -> {
                    AgendaWidget.publish(appContext, call.arguments as Map<*, *>)
                    result.success(null)
                }
                "pin" -> result.success(AgendaWidget.pin(context))
                else -> result.notImplemented()
            }
        }
    }

    fun use(context: Context, block: (FlutterEngine) -> Unit) {
        if (ready) {
            val current = engine
            if (current != null) {
                block(current)
                return
            }
        }
        waiting.add(block)
        if (engine == null) {
            val app = context.applicationContext
            val value = FlutterEngine(app)
            attach(value, app)
            value.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
    }
}

/** 透明桌面输入层基类：支持柔和淡出与瞬发无动画退出。 */
abstract class WidgetSurfaceActivity : Activity() {
    protected var isClosingSurface = false
        private set

    protected fun markClosingSurface() {
        isClosingSurface = true
    }

    protected fun finishImmediately() {
        isClosingSurface = true
        if (android.os.Build.VERSION.SDK_INT >= 34) {
            overrideActivityTransition(OVERRIDE_TRANSITION_CLOSE, 0, 0)
        } else {
            @Suppress("DEPRECATION")
            overridePendingTransition(0, 0)
        }
        super.finish()
    }

    override fun finish() {
        if (isClosingSurface) return
        val surface = window.peekDecorView()
        if (surface == null || !surface.isShown || !ValueAnimator.areAnimatorsEnabled()) {
            finishImmediately()
            return
        }
        isClosingSurface = true
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        surface.animate()
            .alpha(0f)
            .setDuration(110)
            .setInterpolator(AccelerateInterpolator(1.5f))
            .withEndAction {
                @Suppress("DEPRECATION")
                overridePendingTransition(0, 0)
                super.finish()
            }
            .start()
    }
}
