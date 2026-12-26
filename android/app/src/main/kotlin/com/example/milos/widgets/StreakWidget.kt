package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Streak widget — flame tile, big count, seven day circles.
 *
 * Data contract (lib/widget_service.dart):
 *   streak_count Int
 *   streak_days  String  "1,1,1,0,0" — Mon..Sun, 1 = done
 *   streak_today Int     weekday index 0..6 to ring as "today"
 */
class StreakWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val data = widgetData(context)
        val count = num(data, "streak_count")
        val days = parseFlags(str(data, "streak_days"))
        val today = num(data, "streak_today", -1)

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.w_streak)

            views.removeAllViews(R.id.w_sk_days)
            days.forEachIndexed { index, done ->
                views.addView(R.id.w_sk_days, dayCell(context, index, done, index == today))
            }

            views.setTextViewText(R.id.w_sk_count, count.toString())
            views.setOnClickPendingIntent(R.id.w_sk_count, openAppIntent(context, appWidgetId))

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private fun parseFlags(raw: String): List<Int> {
        val parts = raw.split(",").map { it.trim().toIntOrNull() ?: 0 }
        return List(DAY_COUNT) { parts.getOrElse(it) { 0 } }
    }

    private fun dayCell(
        context: Context,
        index: Int,
        done: Int,
        isToday: Boolean,
    ): RemoteViews = WidgetCells.day(context, index, done, isToday)

    private companion object {
        const val DAY_COUNT = 7
    }
}