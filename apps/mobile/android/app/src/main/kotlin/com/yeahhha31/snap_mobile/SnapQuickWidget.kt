package com.yeahhha31.snap_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews

open class SnapQuickWidget(private val only: String? = null) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) {
            val view = RemoteViews(context.packageName, R.layout.snap_quick_widget)
            if (only == "expense") {
                view.setViewVisibility(R.id.snap_widget_income, View.GONE)
            } else {
                view.setOnClickPendingIntent(R.id.snap_widget_income, action(context, "income", 91))
            }
            if (only == "income") {
                view.setViewVisibility(R.id.snap_widget_expense, View.GONE)
            } else {
                view.setOnClickPendingIntent(R.id.snap_widget_expense, action(context, "expense", 92))
            }
            manager.updateAppWidget(id, view)
        }
    }

    private fun action(context: Context, kind: String, request: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction("com.yeahhha31.snap_mobile.QUICK_WIDGET")
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("snapQuickKind", kind)
        return PendingIntent.getActivity(
            context, request, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }
}

class SnapIncomeWidget : SnapQuickWidget("income")

class SnapExpenseWidget : SnapQuickWidget("expense")
