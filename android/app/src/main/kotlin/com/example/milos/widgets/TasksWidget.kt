package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.view.View
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Today's Tasks widget (design phone 02, cream card): up to three of
 * today's tasks with a check circle, time line and importance pill,
 * plus the day progress bar.
 *
 * Keys (written by lib/home_widgets.dart), for rows 0..2:
 *   tk_header, tk_pct (Int)
 *   tk_title_N, tk_sub_N, tk_pill_N, tk_imp_N ("normal"|"important"|"high"),
 *   tk_done_N (Int 0/1), tk_id_N
 * Tapping a check circle queues a "completeTask" action.
 */
class TasksWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_tasks)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "tk_header").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_tk_header, it)
            }

            var anyRowShown = false
            for (slot in 0 until ROWS) {
                val title = str(prefs, "tk_title_$slot")
                val rowId = rowIds[slot]
                if (title.isEmpty()) {
                    views.setViewVisibility(rowId, View.GONE)
                    continue
                }
                anyRowShown = true
                views.setViewVisibility(rowId, View.VISIBLE)

                val done = num(prefs, "tk_done_$slot") != 0
                views.setTextViewText(titles[slot], clip(title, 42))
                views.setTextViewText(subs[slot], clip(str(prefs, "tk_sub_$slot"), 56))
                views.setInt(
                    titles[slot],
                    "setTextColor",
                    color(context, if (done) R.color.hw_muted else R.color.hw_ink),
                )

                views.setTextViewText(checks[slot], if (done) "✓" else "")
                views.setInt(
                    checks[slot],
                    "setBackgroundResource",
                    if (done) R.drawable.hw_circle_done else R.drawable.hw_check_idle,
                )
                views.setInt(checks[slot], "setTextColor", color(context, R.color.hw_ink))

                val pill = str(prefs, "tk_pill_$slot")
                if (pill.isEmpty()) {
                    views.setViewVisibility(pills[slot], View.GONE)
                } else {
                    views.setViewVisibility(pills[slot], View.VISIBLE)
                    views.setTextViewText(pills[slot], pill)
                    val (bg, fg) = when (str(prefs, "tk_imp_$slot")) {
                        "high" -> R.drawable.hw_pill_high to R.color.hw_amber
                        "important" -> R.drawable.hw_pill_important to R.color.hw_pill_blue_ink
                        else -> R.drawable.hw_pill_normal to R.color.hw_teal_ink
                    }
                    views.setInt(pills[slot], "setBackgroundResource", bg)
                    views.setInt(pills[slot], "setTextColor", color(context, fg))
                }

                views.setOnClickPendingIntent(
                    checks[slot],
                    if (done) {
                        openAppIntent(context, appWidgetId * 100 + slot)
                    } else {
                        actionIntent(
                            context,
                            appWidgetId,
                            slot,
                            "completeTask",
                            str(prefs, "tk_id_$slot"),
                        )
                    },
                )
                views.setOnClickPendingIntent(titles[slot], open)
            }

            if (anyRowShown) {
                views.setViewVisibility(R.id.hw_tk_empty, View.GONE)
            } else {
                views.setViewVisibility(R.id.hw_tk_empty, View.VISIBLE)
                views.setTextViewText(
                    R.id.hw_tk_empty,
                    clip(str(prefs, "tk_empty_text", "Nothing added yet"), 48),
                )
            }

            views.setProgressBar(
                R.id.hw_tk_bar,
                100,
                num(prefs, "tk_pct").coerceIn(0, 100),
                false,
            )
            views.setOnClickPendingIntent(R.id.hw_tk_root, open)
            views.setOnClickPendingIntent(R.id.hw_tk_link, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private companion object {
        const val ROWS = 3
        val rowIds = intArrayOf(R.id.hw_tk_row0, R.id.hw_tk_row1, R.id.hw_tk_row2)
        val checks = intArrayOf(R.id.hw_tk_check0, R.id.hw_tk_check1, R.id.hw_tk_check2)
        val titles = intArrayOf(R.id.hw_tk_title0, R.id.hw_tk_title1, R.id.hw_tk_title2)
        val subs = intArrayOf(R.id.hw_tk_sub0, R.id.hw_tk_sub1, R.id.hw_tk_sub2)
        val pills = intArrayOf(R.id.hw_tk_pill0, R.id.hw_tk_pill1, R.id.hw_tk_pill2)
    }
}
