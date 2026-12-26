package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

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
        val data = widgetData(context)
        val pct = num(data, "progress_pct").coerceIn(0, 100)
        val done = num(data, "progress_done")
        val total = num(data, "progress_total")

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
            views.setTextViewText(
                R.id.w_pg_streak,
                num(data, "progress_streak").toString(),
            )
            views.setTextViewText(R.id.w_pg_note, str(data, "progress_note"))

            views.removeAllViews(R.id.w_pg_days)
            val days = parseFlags(str(data, "progress_days"))
            val today = num(data, "progress_today", -1)
            days.forEachIndexed { index, value ->
                views.addView(R.id.w_pg_days, WidgetCells.day(context, index, value, index == today))
            }

            // RemoteViews has no setViewScaleX, so pick the nearest fill level.
            views.setInt(R.id.w_pg_fill, "setBackgroundResource", fillFor(pct))
            views.setOnClickPendingIntent(R.id.w_pg_pct, openAppIntent(context, appWidgetId))

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    /** Nearest supported fill level for the progress bar. */
    private fun fillFor(pct: Int): Int = when {
        pct >= 75 -> R.drawable.w_fill_100
        pct >= 50 -> R.drawable.w_fill_75
        pct >= 25 -> R.drawable.w_fill_50
        else -> R.drawable.w_fill_25
    }

    private fun parseFlags(raw: String): List<Int> {
        val parts = raw.split(",").map { it.trim().toIntOrNull() ?: 0 }
        return List(7) { parts.getOrElse(it) { 0 } }
    }
}