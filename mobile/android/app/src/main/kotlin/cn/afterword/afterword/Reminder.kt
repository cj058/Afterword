package cn.afterword.afterword

import android.app.*
import android.content.*
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import java.time.*
import kotlinx.coroutines.*

class Reminder : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                Store(context).use { store ->
                    val now = LocalDateTime.now()
                    val list = upcoming(store, now.toLocalDate())
                    // 系统可能推迟普通闹钟，发送前复核状态与免打扰区间。
                    if (now.hour in 8..21 && intent.action == ACTION) {
                        val at = intent.getStringExtra("at")
                        list
                            .filter {
                                it.at.toString() == at && it.at.toLocalDate() == now.toLocalDate()
                            }
                            .forEach { notify(context, it) }
                    }
                    schedule(context, store)
                }
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        private const val ACTION = "cn.afterword.afterword.REMIND"

        private data class Item(val at: LocalDateTime, val title: String, val english: Boolean)

        private fun upcoming(store: Store, day: LocalDate): List<Item> {
            if (store.setting("reminders") != "true") return emptyList()
            val tasks = listOf(day, day.plusWeeks(1)).flatMap { store.plans(it) }
            val items =
                tasks
                    .mapNotNull {
                        val at =
                            runCatching { LocalDateTime.parse(it["date"] + "T" + it["time"]) }
                                .getOrNull()
                        if (it["status"] == "pending" && at != null && at.hour in 8..21)
                            Item(at, it.getValue("title"), it["kind"] == "english")
                        else null
                    }
                    .toMutableList()
            if (store.setting("daily-listening") == "true") {
                for (n in 0..6) {
                    val d = day.plusDays(n.toLong())
                    val at = d.atTime(20, 30)
                    if (
                        items.none { it.english && it.at == at } &&
                            store.activities(d).none {
                                it["kind"] == "english" &&
                                    it.getValue("occurred_at").startsWith(d.toString())
                            }
                    )
                        items.add(Item(at, "每日听一小段", true))
                }
            }
            return items
        }

        // 只保留最近一次唤醒，任务变更、重启、跨日后重新计算。
        @Synchronized
        fun schedule(context: Context, store: Store) {
            val alarm = context.getSystemService(AlarmManager::class.java)
            val now = LocalDateTime.now()
            val next =
                upcoming(store, now.toLocalDate()).map { it.at }.filter { it > now }.minOrNull()
                    ?: now.toLocalDate().plusDays(1).atStartOfDay()
            val intent =
                Intent(context, Reminder::class.java)
                    .setAction(ACTION)
                    .putExtra("at", next.toString())
            val op =
                PendingIntent.getBroadcast(
                    context,
                    0,
                    intent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
            if (store.setting("reminders") != "true") alarm.cancel(op)
            else
                alarm.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    next.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),
                    op,
                )
        }

        @android.annotation.SuppressLint("MissingPermission")
        private fun notify(context: Context, item: Item) {
            val nm = NotificationManagerCompat.from(context)
            if (!nm.areNotificationsEnabled()) return
            if (Build.VERSION.SDK_INT >= 26)
                nm.createNotificationChannel(
                    NotificationChannel("plan", "计划提醒", NotificationManager.IMPORTANCE_DEFAULT)
                )
            val open =
                Intent(context, MainActivity::class.java)
                    .putExtra("screen", if (item.english) "听读" else "今日")
            val op =
                PendingIntent.getActivity(
                    context,
                    item.hashCode(),
                    open,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
            nm.notify(
                item.hashCode(),
                NotificationCompat.Builder(context, "plan")
                    .setSmallIcon(R.drawable.ic_notification)
                    .setContentTitle(item.title)
                    .setContentText("查看今日安排")
                    .setContentIntent(op)
                    .setAutoCancel(true)
                    .build(),
            )
        }
    }
}
