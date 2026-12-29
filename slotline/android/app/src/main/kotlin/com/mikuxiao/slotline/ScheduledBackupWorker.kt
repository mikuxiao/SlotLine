package com.mikuxiao.slotline

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * 零危险权限、无常驻前台服务的 Android 原生定时备份调度器与 WorkManager 执行器：
 * - 本地定时备份（`local`）与网盘定时备份（`cloud`）各自独立注册唯一周期任务；
 * - 后台触发时复用单例 [WidgetRuntime] 无头 FlutterEngine，与主界面共用同一 Drift/Riverpod 底座，避免双引擎并发锁库；
 * - 支持每 6/12 小时固定间隔，以及每日指定时刻 / 每周指定星期与时刻的初始延迟对齐；
 * - 网盘定时默认应用 `NetworkType.UNMETERED`（仅 Wi-Fi）系统级约束，失败支持指数退避重试。
 */
internal object BackupScheduleManager {
    const val WORKER_CHANNEL = "slotline/backup_worker"
    const val UNIQUE_LOCAL_WORK = "slotline_scheduled_local_backup"
    const val UNIQUE_CLOUD_WORK = "slotline_scheduled_cloud_backup"
    const val INPUT_TARGET = "target"
    const val TARGET_LOCAL = "local"
    const val TARGET_CLOUD = "cloud"

    private const val PREFS_NAME = "slotline_backup_scheduler_v1"
    private const val KEY_SIG_PREFIX = "sig_"

    fun syncSchedule(context: Context, args: Map<*, *>): Map<String, Any?> {
        val appContext = context.applicationContext
        val localRaw = args["local"] as? Map<*, *>
        val cloudRaw = args["cloud"] as? Map<*, *>
        val localScheduled = applyTarget(appContext, TARGET_LOCAL, UNIQUE_LOCAL_WORK, localRaw)
        val cloudScheduled = applyTarget(appContext, TARGET_CLOUD, UNIQUE_CLOUD_WORK, cloudRaw)
        return mapOf(
            "localScheduled" to localScheduled,
            "cloudScheduled" to cloudScheduled,
        )
    }

    private fun applyTarget(
        appContext: Context,
        target: String,
        uniqueWorkName: String,
        config: Map<*, *>?,
    ): Boolean {
        val wm = WorkManager.getInstance(appContext)
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val sigKey = "$KEY_SIG_PREFIX$target"

        val enabled = config?.get("enabled") == true
        val schedule = (config?.get("schedule") as? String)?.trim().orEmpty()
        if (!enabled || schedule.isEmpty() || schedule == "off") {
            wm.cancelUniqueWork(uniqueWorkName)
            prefs.edit().remove(sigKey).apply()
            return false
        }

        val hour = ((config["hour"] as? Number)?.toInt() ?: 23).coerceIn(0, 23)
        val minute = ((config["minute"] as? Number)?.toInt() ?: 0).coerceIn(0, 59)
        val weekday = ((config["weekday"] as? Number)?.toInt() ?: 7).coerceIn(1, 7)
        val customIntervalMinutes = ((config["customIntervalMinutes"] as? Number)?.toLong() ?: 180L)
            .coerceIn(15L, 30L * 24L * 60L)
        val wifiOnly = config["wifiOnly"] == true
        val forceReschedule = config["forceReschedule"] == true
        val lastRunMs = (config["lastRunMs"] as? Number)?.toLong() ?: 0L

        val repeatMinutes: Long = when (schedule) {
            "every_6h" -> 6L * 60L
            "every_12h" -> 12L * 60L
            "daily" -> 24L * 60L
            "weekly" -> 7L * 24L * 60L
            "custom" -> customIntervalMinutes
            else -> {
                wm.cancelUniqueWork(uniqueWorkName)
                prefs.edit().remove(sigKey).apply()
                return false
            }
        }

        val signature = "$schedule|$hour|$minute|$weekday|$customIntervalMinutes|$wifiOnly"
        val prevSig = prefs.getString(sigKey, null)
        val hasActiveWork = hasEnqueuedOrRunningWork(wm, uniqueWorkName)
        if (!forceReschedule && prevSig == signature && hasActiveWork) {
            return true
        }

        val initialDelayMs = computeInitialDelayMs(
            schedule = schedule,
            hour = hour,
            minute = minute,
            isoWeekday = weekday,
            customIntervalMinutes = customIntervalMinutes,
            lastRunMs = lastRunMs,
        )

        val constraints = Constraints.Builder().apply {
            if (target == TARGET_CLOUD) {
                setRequiredNetworkType(
                    if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED
                )
            } else {
                setRequiredNetworkType(NetworkType.NOT_REQUIRED)
            }
        }.build()

        val inputData = Data.Builder()
            .putString(INPUT_TARGET, target)
            .build()

        val request = PeriodicWorkRequestBuilder<ScheduledBackupWorker>(
            repeatMinutes,
            TimeUnit.MINUTES,
        )
            .setInitialDelay(initialDelayMs, TimeUnit.MILLISECONDS)
            .setConstraints(constraints)
            .setInputData(inputData)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.MINUTES)
            .addTag("slotline_backup")
            .addTag("slotline_backup_$target")
            .build()

        val policy = if (prevSig == signature && !forceReschedule) {
            ExistingPeriodicWorkPolicy.KEEP
        } else {
            ExistingPeriodicWorkPolicy.CANCEL_AND_REENQUEUE
        }
        wm.enqueueUniquePeriodicWork(uniqueWorkName, policy, request)
        prefs.edit().putString(sigKey, signature).apply()
        return true
    }

    private fun hasEnqueuedOrRunningWork(wm: WorkManager, uniqueWorkName: String): Boolean {
        return try {
            val infos = wm.getWorkInfosForUniqueWork(uniqueWorkName).get(2, TimeUnit.SECONDS)
            infos.any { info ->
                info.state == WorkInfo.State.ENQUEUED ||
                    info.state == WorkInfo.State.RUNNING ||
                    info.state == WorkInfo.State.BLOCKED
            }
        } catch (_: Exception) {
            false
        }
    }

    /**
     * 计算下一次触发距今的初始延迟毫秒数：
     * - `daily` / `weekly` 精准对齐本地墙钟目标时刻；
     * - `every_6h` / `every_12h` 基于 `lastRunMs` 计算剩余时间（若从未备份过，则 15 分钟后首次执行）。
     */
    internal fun computeInitialDelayMs(
        schedule: String,
        hour: Int,
        minute: Int,
        isoWeekday: Int,
        customIntervalMinutes: Long = 180L,
        lastRunMs: Long,
        nowMs: Long = System.currentTimeMillis(),
    ): Long {
        val minDelayMs = TimeUnit.MINUTES.toMillis(1)
        return when (schedule) {
            "every_6h", "every_12h", "custom" -> {
                val intervalMs = when (schedule) {
                    "every_6h" -> TimeUnit.HOURS.toMillis(6L)
                    "every_12h" -> TimeUnit.HOURS.toMillis(12L)
                    else -> TimeUnit.MINUTES.toMillis(customIntervalMinutes.coerceIn(15L, 30L * 24L * 60L))
                }
                if (lastRunMs > 0L) {
                    val remaining = (lastRunMs + intervalMs) - nowMs
                    if (remaining > minDelayMs) remaining else minDelayMs
                } else {
                    minOf(TimeUnit.MINUTES.toMillis(15), intervalMs)
                }
            }

            "daily" -> {
                val target = Calendar.getInstance().apply {
                    timeInMillis = nowMs
                    set(Calendar.HOUR_OF_DAY, hour)
                    set(Calendar.MINUTE, minute)
                    set(Calendar.SECOND, 0)
                    set(Calendar.MILLISECOND, 0)
                    if (timeInMillis <= nowMs + 30_000L) {
                        add(Calendar.DAY_OF_YEAR, 1)
                    }
                }
                (target.timeInMillis - nowMs).coerceAtLeast(minDelayMs)
            }

            "weekly" -> {
                // Dart DateTime.weekday: Monday=1 .. Sunday=7 -> Calendar: Sunday=1, Monday=2 .. Saturday=7
                val calDayOfWeek = if (isoWeekday == 7) Calendar.SUNDAY else isoWeekday + 1
                val target = Calendar.getInstance().apply {
                    timeInMillis = nowMs
                    set(Calendar.HOUR_OF_DAY, hour)
                    set(Calendar.MINUTE, minute)
                    set(Calendar.SECOND, 0)
                    set(Calendar.MILLISECOND, 0)
                    val currentDow = get(Calendar.DAY_OF_WEEK)
                    var daysAhead = (calDayOfWeek - currentDow + 7) % 7
                    if (daysAhead == 0 && timeInMillis <= nowMs + 30_000L) {
                        daysAhead = 7
                    }
                    add(Calendar.DAY_OF_YEAR, daysAhead)
                }
                (target.timeInMillis - nowMs).coerceAtLeast(minDelayMs)
            }

            else -> minDelayMs
        }
    }
}

class ScheduledBackupWorker(
    appContext: Context,
    workerParams: WorkerParameters,
) : Worker(appContext, workerParams) {

    override fun doWork(): Result {
        val target = inputData.getString(BackupScheduleManager.INPUT_TARGET)
            ?: return Result.success()

        val latch = CountDownLatch(1)
        val outcomeRef = AtomicReference("failed")
        val mainHandler = Handler(Looper.getMainLooper())

        mainHandler.post {
            try {
                WidgetRuntime.use(applicationContext) { engine ->
                    val channel = MethodChannel(
                        engine.dartExecutor.binaryMessenger,
                        BackupScheduleManager.WORKER_CHANNEL,
                    )
                    channel.invokeMethod(
                        "runScheduledBackup",
                        mapOf(
                            "target" to target,
                            "source" to "workmanager",
                        ),
                        object : MethodChannel.Result {
                            override fun success(result: Any?) {
                                val map = result as? Map<*, *>
                                outcomeRef.set((map?.get("outcome") as? String) ?: "success")
                                latch.countDown()
                            }

                            override fun error(
                                errorCode: String,
                                errorMessage: String?,
                                errorDetails: Any?,
                            ) {
                                outcomeRef.set(
                                    if (errorCode == "RETRY") "retry" else "failed"
                                )
                                latch.countDown()
                            }

                            override fun notImplemented() {
                                outcomeRef.set("failed")
                                latch.countDown()
                            }
                        },
                    )
                }
            } catch (_: Exception) {
                outcomeRef.set("retry")
                latch.countDown()
            }
        }

        val completed = try {
            latch.await(90, TimeUnit.SECONDS)
        } catch (_: InterruptedException) {
            false
        }

        if (!completed) {
            return if (runAttemptCount < 2) Result.retry() else Result.success()
        }

        return when (outcomeRef.get()) {
            "retry" -> if (runAttemptCount < 3) Result.retry() else Result.success()
            else -> Result.success()
        }
    }
}
