package com.yeahhha31.snap_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import org.json.JSONObject

class SnapFinanceWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val content = read(context)
        val active = content.optLong("widgetAccessUntil") > System.currentTimeMillis()
        val labels = content.optJSONObject("labels")
        for (id in ids) {
            val view = RemoteViews(context.packageName, R.layout.snap_finance_widget)
            view.setTextViewText(R.id.snap_widget_balance_label,
                labels?.optString("balance", "Balance") ?: "Snap Plus")
            view.setTextViewText(R.id.snap_widget_budget_label,
                labels?.optString("budget", "Available today") ?: "Snap")
            val balance = content.optJSONArray("balance")
            val budget = content.optJSONArray("budget")
            view.setTextViewText(R.id.snap_widget_balance_amount,
                if (active && balance != null && balance.length() > 0) balance.optString(0) else "—")
            view.setTextViewText(R.id.snap_widget_budget_amount,
                if (active && budget != null && budget.length() > 0) budget.optString(0) else "—")
            val goals = content.optJSONArray("goals")
            val goal = if (active) goals?.optJSONObject(0) else null
            view.setTextViewText(R.id.snap_widget_goal_text,
                goal?.let { it.optString("name") + " · " + it.optInt("progress") + "%" } ?: "")
            val launch = PendingIntent.getActivity(context, 93,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            view.setOnClickPendingIntent(R.id.snap_finance_widget, launch)
            manager.updateAppWidget(id, view)
        }
    }

    companion object {
        private fun preferences(context: Context) =
            context.getSharedPreferences("snap_finance_widget", Context.MODE_PRIVATE)

        private fun read(context: Context): JSONObject =
            runCatching { JSONObject(preferences(context).getString("summary", "{}") ?: "{}") }
                .getOrDefault(JSONObject())

        fun publish(context: Context, payload: Map<String, Any?>) {
            val summary = JSONObject(payload.filterKeys {
                it in setOf("widgetAccessUntil", "labels", "balance", "budget", "goals")
            }).toString()
            if (preferences(context).getString("summary", "") == summary) return
            preferences(context).edit().putString("summary", summary).apply()
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, SnapFinanceWidget::class.java))
            SnapFinanceWidget().onUpdate(context, manager, ids)
        }
    }
}
