package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Color
import android.widget.RemoteViews
import com.example.milos.R
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * Daily progress widget (2x2) — percentage, counts, streak and 7-day dots.
 *
 * Data contract (lib/widget_service.dart):
 *   progress_pct     Int    0..100
 *   progress_done    Int
 *   progress_total   Int
 *   progress_streak  Int
 *   progress_note    String
 *   progress_days    String "1,1,1,0,0,0,0"
 *   progress_today   Int    weekday index 0..6
 */
class ProgressWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val data = HomeWidgetPlugin.getData(context)
        val pct = data.getInt("progress_pct", 0).coerceIn(0, 100)
        val done = data.getInt("progress_done", 0)
        val total = data.getInt("progress_total", 0)

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.w_progress)

            views.setTextViewText(R.id.w_pg_pct, "$pct%")
            views.setTextViewText(
                R.id.w_pg_of,
                if (total <= 0) context.resources.getString(R.string.w_empty_tasks)
                else "$done of $total done today",
            )
            views.setTextViewText(R.id.w_pg_done, done.toString())
            views.setTextViewText(R.id.w_pg_left, (total - done).coerceAtLeast(0).toString())
            views.setTextViewText(R.id.w_pg_streak, data.getInt("progress_streak", 0).toString())
            views.setTextViewText(R.id.w_pg_note, data.getString("progress_note").orDefault(""))

            views.removeAllViews(R.id.w_pg_days)
            val days = parseFlags(data.getString("progress_days").orDefault(""))
            val today = data.getInt("progress_today", -1)
            days.forEachIndexed { index, value ->
                views.addView(R.id.w_pg_days, WidgetCells.day(context, index, value, index == today))
            }

            views.setViewScaleX(
                R.id.w_pg_fill,
                (pct / 100f).coerceIn(0.02f, 1f),
            )
            views.setOnClickPendingIntent(R.id.w_pg_pct, openAppIntent(context, appWidgetId))

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private fun parseFlags(raw: String): List<Int> {
        val parts = raw.split(",").map { it.trim().toIntOrNull() ?: 0 }
        return List(7) { parts.getOrElse(it) { 0 } }
    }
}