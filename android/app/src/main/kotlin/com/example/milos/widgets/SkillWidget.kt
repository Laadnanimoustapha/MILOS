package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Paint
import android.view.View
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Skill Progress widget (design 04-skill-progress, cream card): the
 * active learning skill, its sub-line and big percentage on the
 * right, then a window of skill steps with square markers (done =
 * teal check with struck-through title, current = amber "›",
 * upcoming = soft number) and a teal progress bar at the bottom.
 *
 * Keys (written by lib/home_widgets.dart):
 *   sl_header, sl_name, sl_sub, sl_pct_label, sl_pct (Int),
 *   sl_empty_text
 *   for rows 0..3, when a step is shown:
 *   sl_step_title_N, sl_step_date_N, sl_step_mark_N,
 *   sl_step_state_N ("done"|"current"|"todo")
 */
class SkillWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_skill)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "sl_header").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_sl_header, it)
            }
            views.setTextViewText(R.id.hw_sl_name, clip(str(prefs, "sl_name"), 40))
            views.setTextViewText(R.id.hw_sl_sub, clip(str(prefs, "sl_sub"), 48))
            str(prefs, "sl_pct_label").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_sl_pct_label, it)
            }
            views.setTextViewText(R.id.hw_sl_pct, "${num(prefs, "sl_pct").coerceIn(0, 100)}%")

            // At short placed heights show three steps instead of
            // clipping the fourth row and the bar out of the card.
            val maxHeightDp = appWidgetManager
                .getAppWidgetOptions(appWidgetId)
                .getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, Int.MAX_VALUE)
            val visibleRows = if (maxHeightDp < 205) 3 else ROWS

            var anyStepShown = false
            for (slot in 0 until ROWS) {
                val title = str(prefs, "sl_step_title_$slot")
                val shown = title.isNotEmpty() && slot < visibleRows
                views.setViewVisibility(
                    rows[slot],
                    if (shown) View.VISIBLE else View.GONE,
                )
                if (!shown) continue
                anyStepShown = true

                views.setTextViewText(titles[slot], clip(title, 42))
                views.setTextViewText(dates[slot], str(prefs, "sl_step_date_$slot"))
                views.setTextViewText(marks[slot], str(prefs, "sl_step_mark_$slot"))

                val state = str(prefs, "sl_step_state_$slot", "todo")
                val done = state == "done"
                val (bg, markColor, titleColor) = when (state) {
                    "done" -> Triple(
                        R.drawable.hw_marker_done,
                        R.color.hw_ink,
                        R.color.hw_muted,
                    )
                    "current" -> Triple(
                        R.drawable.hw_marker_current,
                        R.color.hw_ink,
                        R.color.hw_ink,
                    )
                    else -> Triple(
                        R.drawable.hw_marker_todo,
                        R.color.hw_teal_ink,
                        R.color.hw_ink,
                    )
                }
                views.setInt(marks[slot], "setBackgroundResource", bg)
                views.setInt(marks[slot], "setTextColor", color(context, markColor))
                views.setInt(titles[slot], "setTextColor", color(context, titleColor))
                views.setInt(
                    titles[slot],
                    "setPaintFlags",
                    Paint.ANTI_ALIAS_FLAG or
                        (if (done) Paint.STRIKE_THRU_TEXT_FLAG else 0),
                )
            }

            // Hairline dividers only between two visible step rows.
            for (slot in 0 until DIVIDERS.size) {
                val thisShown = str(prefs, "sl_step_title_$slot").isNotEmpty() &&
                    slot < visibleRows
                val nextShown = str(prefs, "sl_step_title_${slot + 1}").isNotEmpty() &&
                    slot + 1 < visibleRows
                views.setViewVisibility(
                    DIVIDERS[slot],
                    if (thisShown && nextShown) View.VISIBLE else View.GONE,
                )
            }

            // No steps (no skill yet): show the empty-state line in
            // place of the step rows instead of a bare empty card.
            if (anyStepShown) {
                views.setViewVisibility(R.id.hw_sl_empty, View.GONE)
            } else {
                views.setViewVisibility(R.id.hw_sl_empty, View.VISIBLE)
                views.setTextViewText(
                    R.id.hw_sl_empty,
                    clip(str(prefs, "sl_empty_text"), 90),
                )
            }

            views.setProgressBar(
                R.id.hw_sl_bar,
                100,
                num(prefs, "sl_pct").coerceIn(0, 100),
                false,
            )
            views.setOnClickPendingIntent(R.id.hw_sl_root, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private companion object {
        const val ROWS = 4
        val rows = intArrayOf(
            R.id.hw_sl_step0, R.id.hw_sl_step1, R.id.hw_sl_step2, R.id.hw_sl_step3,
        )
        val marks = intArrayOf(
            R.id.hw_sl_mark0, R.id.hw_sl_mark1, R.id.hw_sl_mark2, R.id.hw_sl_mark3,
        )
        val titles = intArrayOf(
            R.id.hw_sl_step_title0, R.id.hw_sl_step_title1,
            R.id.hw_sl_step_title2, R.id.hw_sl_step_title3,
        )
        val dates = intArrayOf(
            R.id.hw_sl_step_date0, R.id.hw_sl_step_date1,
            R.id.hw_sl_step_date2, R.id.hw_sl_step_date3,
        )
        val DIVIDERS = intArrayOf(R.id.hw_sl_div0, R.id.hw_sl_div1, R.id.hw_sl_div2)
    }
}
