package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Daily Progress widget (design phone 01, PROGRESS card): today's
 * completion percentage, counts, streak line and progress bar.
 *
 * Keys (written by lib/home_widgets.dart):
 *   pg_header, pg_link, pg_pct (Int), pg_of, pg_streak, pg_note
 */
class ProgressWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_progress)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "pg_header").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_pg_header, it)
            }
            str(prefs, "pg_link").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_pg_link, it)
            }
            views.setTextViewText(
                R.id.hw_pg_pct,
                "${num(prefs, "pg_pct").coerceIn(0, 100)}%",
            )
            views.setTextViewText(R.id.hw_pg_of, clip(str(prefs, "pg_of"), 64))
            views.setTextViewText(R.id.hw_pg_streak, clip(str(prefs, "pg_streak"), 48))
            views.setTextViewText(R.id.hw_pg_note, clip(str(prefs, "pg_note"), 48))
            views.setProgressBar(
                R.id.hw_pg_bar,
                100,
                num(prefs, "pg_pct").coerceIn(0, 100),
                false,
            )
            views.setOnClickPendingIntent(R.id.hw_pg_root, open)
            views.setOnClickPendingIntent(R.id.hw_pg_link, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
