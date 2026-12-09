package com.yeahhha31.snap_mobile

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

class SnapReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            val rows = JSONArray(prefs(context).getString("schedule", "[]"))
            for (index in 0 until rows.length()) schedule(context, rows.getJSONObject(index))
            return
        }
        val id = intent.getStringExtra("id") ?: return
        val title = intent.getStringExtra("title") ?: return
        val body = intent.getStringExtra("body") ?: return
        post(context, id, title, body, intent.getBooleanExtra("quiet", false))
    }

    companion object {
        fun post(context: Context, id: String, title: String, body: String, quiet: Boolean): Boolean {
            if (Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                    PackageManager.PERMISSION_GRANTED
            ) return false
            val manager = context.getSystemService(NotificationManager::class.java)
            if (!manager.areNotificationsEnabled()) return false
            val channelId = if (quiet) "snap-reminders-quiet" else "snap-reminders"
            if (Build.VERSION.SDK_INT >= 26) {
                val channel = NotificationChannel(
                    channelId, context.applicationInfo.loadLabel(context.packageManager),
                    if (quiet) NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_DEFAULT,
                )
                manager.createNotificationChannel(channel)
            }
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val notification = if (Build.VERSION.SDK_INT >= 26) {
                Notification.Builder(context, channelId)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context).setDefaults(if (quiet) 0 else Notification.DEFAULT_SOUND)
            }
            manager.notify(id, 0, notification
                .setSmallIcon(R.drawable.ic_snap_notification)
                .setContentTitle(title).setContentText(body)
                .setContentIntent(open).setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .build())
            return true
        }

        private fun prefs(context: Context) =
            context.getSharedPreferences("snap_reminders", Context.MODE_PRIVATE)

        private fun alarmIntent(context: Context, id: String): Intent =
            Intent(context, SnapReminderReceiver::class.java)
                .setData(android.net.Uri.Builder().scheme("snap-reminder")
                    .authority("local").appendPath(id).build())
                .putExtra("id", id)

        private fun schedule(context: Context, row: JSONObject) {
            val whenMs = row.getLong("when")
            if (whenMs <= System.currentTimeMillis()) return
            val intent = alarmIntent(context, row.getString("id"))
                .putExtra("title", row.getString("title"))
                .putExtra("body", row.getString("body"))
                .putExtra("quiet", row.optBoolean("quiet"))
            val pending = PendingIntent.getBroadcast(
                context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            context.getSystemService(AlarmManager::class.java)
                .setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenMs, pending)
        }

        fun replace(context: Context, entries: List<Map<String, Any?>>) {
            val prefs = prefs(context)
            val former = JSONArray(prefs.getString("schedule", "[]"))
            val next = JSONArray(entries.map { JSONObject(it) })
            if (former.toString() == next.toString()) return
            val alarms = context.getSystemService(AlarmManager::class.java)
            for (index in 0 until former.length()) {
                val id = former.getJSONObject(index).getString("id")
                val pending = PendingIntent.getBroadcast(
                    context, 0, alarmIntent(context, id),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_NO_CREATE,
                )
                if (pending != null) {
                    alarms.cancel(pending)
                    pending.cancel()
                }
            }
            prefs.edit().putString("schedule", next.toString()).apply()
            for (index in 0 until next.length()) schedule(context, next.getJSONObject(index))
        }
    }
}
