package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Evening Close widget (design 05-evening-close): date label, title,
 * today's finished/slipped counts as two white stat tiles, tomorrow's
 * one thing on a black card, the teal analyze button and the gentle
 * note. The button opens MILOS (analysis runs in the app).
 *
 * Keys (written by lib/home_widgets.dart):
 *   ev_label, ev_title, ev_finished (Int), ev_slipped (Int),
 *   ev_tomorrow_label, ev_tomorrow, ev_button, ev_note
 */
class EveningWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_evening)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "ev_label").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_ev_label, it)
            }
            str(prefs, "ev_title").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_ev_title, it)
            }
            str(prefs, "ev_finished_label").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_ev_finished_label, it)
            }
            str(prefs, "ev_slipped_label").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_ev_slipped_label, it)
            }
            views.setTextViewText(R.id.hw_ev_finished, num(prefs, "ev_finished").toString())
            views.setTextViewText(R.id.hw_ev_slipped, num(prefs, "ev_slipped").toString())
            str(prefs, "ev_tomorrow_label").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_ev_tomorrow_label, it)
            }
            views.setTextViewText(
                R.id.hw_ev_tomorrow,
                clip(str(prefs, "ev_tomorrow"), 64),
            )
            views.setTextViewText(
                R.id.hw_ev_analyze,
                clip(str(prefs, "ev_button", "Analyze with Milos"), 40),
            )
            views.setTextViewText(R.id.hw_ev_note, clip(str(prefs, "ev_note"), 76))

            views.setOnClickPendingIntent(R.id.hw_ev_analyze, open)
            views.setOnClickPendingIntent(R.id.hw_ev_root, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
