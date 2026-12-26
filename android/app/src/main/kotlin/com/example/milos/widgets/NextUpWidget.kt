package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Next Up widget (design phone 01): focus task, prayers remaining and
 * the next habit, one tappable row each.
 *
 * Keys (written by lib/home_widgets.dart):
 *   nu_header, nu_focus_label, nu_focus_sub,
 *   nu_prayers_title, nu_prayers_sub, nu_habit_label, nu_habit_sub
 */
class NextUpWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_next_up)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "nu_header").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_nu_header, it)
            }
            str(prefs, "nu_focus_label").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_nu_focus_title, it)
            }
            views.setTextViewText(
                R.id.hw_nu_focus_sub,
                clip(str(prefs, "nu_focus_sub"), 48),
            )
            views.setTextViewText(
                R.id.hw_nu_prayers_title,
                clip(str(prefs, "nu_prayers_title"), 36),
            )
            views.setTextViewText(
                R.id.hw_nu_prayers_sub,
                clip(str(prefs, "nu_prayers_sub"), 48),
            )
            str(prefs, "nu_habit_label").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_nu_habit_title, it)
            }
            views.setTextViewText(
                R.id.hw_nu_habit_sub,
                clip(str(prefs, "nu_habit_sub"), 48),
            )

            views.setOnClickPendingIntent(R.id.hw_nu_root, open)
            views.setOnClickPendingIntent(R.id.hw_nu_focus_row, open)
            views.setOnClickPendingIntent(R.id.hw_nu_prayers_row, open)
            views.setOnClickPendingIntent(R.id.hw_nu_habit_row, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
