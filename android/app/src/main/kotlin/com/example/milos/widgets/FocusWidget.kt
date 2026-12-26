package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * Focus task widget — the single most important thing right now.
 *
 * Data contract (lib/widget_service.dart):
 *   focus_title  String
 *   focus_window String  "9:00 — 10:30"
 *   focus_meta   String  "HIGH · daily"
 *   focus_id     String  task id for the DONE tap (empty = open app only)
 */
class FocusWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val data = HomeWidgetPlugin.getData(context)
        val title = data.getString("focus_title").orFallback("")

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.w_focus)

            if (title.isEmpty()) {
                views.setTextViewText(R.id.w_fc_title, context.getString(R.string.w_no_focus))
                views.setTextViewText(R.id.w_fc_meta, "")
                views.setTextViewText(R.id.w_fc_window, "")
                views.setViewVisibility(R.id.w_fc_done, android.view.View.GONE)
            } else {
                views.setTextViewText(R.id.w_fc_title, clipText(title, 60))
                views.setTextViewText(
                    R.id.w_fc_window,
                    data.getString("focus_window").orFallback(""),
                )
                views.setTextViewText(
                    R.id.w_fc_meta,
                    data.getString("focus_meta").orFallback(""),
                )
                views.setViewVisibility(R.id.w_fc_done, android.view.View.VISIBLE)

                val taskId = data.getString("focus_id").orFallback("")
                views.setOnClickPendingIntent(
                    R.id.w_fc_done,
                    if (taskId.isEmpty()) {
                        openAppIntent(context, appWidgetId)
                    } else {
                        actionIntent(context, appWidgetId, "completeTask", taskId)
                    },
                )
            }

            views.setOnClickPendingIntent(
                R.id.w_fc_title,
                openAppIntent(context, appWidgetId),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}