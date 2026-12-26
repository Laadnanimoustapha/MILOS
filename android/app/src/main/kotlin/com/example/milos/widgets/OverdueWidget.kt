package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.view.View
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Overdue Rollover widget (design 06-overdue-rollover): section
 * header with a red count badge, up to three overdue rows (accent
 * bar, title, late sub-line, "Move to Today" pill) and the black
 * "Move all to Today" button. Tapping a pill or the button moves
 * the task(s) to today in the widget immediately via
 * WidgetActionReceiver; Dart applies the move to TaskStore on the
 * next app open and re-pushes.
 *
 * Keys (written by lib/home_widgets.dart), for rows 0..2:
 *   od_header, od_count_text, od_total (Int), od_empty_text, od_all_text
 *   od_title_N, od_sub_N, od_move_N, od_id_N, od_high_N (Int 0/1)
 */
class OverdueWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_overdue)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "od_header").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_od_header, it)
            }

            val total = num(prefs, "od_total")
            val shownTotal = if (prefs.contains("od_total")) {
                total
            } else {
                (0 until ROWS).count { str(prefs, "od_title_$it").isNotEmpty() }
            }
            views.setTextViewText(
                R.id.hw_od_count,
                str(prefs, "od_count_text", "$shownTotal"),
            )

            // At short placed heights show two rows so the Move-all
            // button stays inside the card.
            val maxHeightDp = appWidgetManager
                .getAppWidgetOptions(appWidgetId)
                .getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, Int.MAX_VALUE)
            val visibleRows = if (maxHeightDp < 190) 2 else ROWS

            var anyRowShown = false
            for (slot in 0 until ROWS) {
                val title = str(prefs, "od_title_$slot")
                val shown = title.isNotEmpty() && slot < visibleRows
                views.setViewVisibility(
                    rows[slot],
                    if (shown) View.VISIBLE else View.GONE,
                )
                views.setViewVisibility(
                    dividers[slot],
                    if (shown && slot + 1 < visibleRows &&
                        str(prefs, "od_title_${slot + 1}").isNotEmpty()
                    ) {
                        View.VISIBLE
                    } else {
                        View.GONE
                    },
                )
                if (!shown) continue
                anyRowShown = true

                val high = num(prefs, "od_high_$slot") != 0
                views.setInt(
                    bars[slot],
                    "setBackgroundResource",
                    if (high) R.drawable.hw_accent_amber else R.drawable.hw_accent_danger,
                )
                views.setTextViewText(titles[slot], clip(title, 40))
                views.setTextViewText(subs[slot], clip(str(prefs, "od_sub_$slot"), 44))
                views.setInt(
                    subs[slot],
                    "setTextColor",
                    color(context, if (high) R.color.hw_amber else R.color.hw_danger),
                )
                views.setTextViewText(
                    moves[slot],
                    clip(str(prefs, "od_move_$slot", "Move to Today"), 24),
                )
                views.setOnClickPendingIntent(
                    moves[slot],
                    actionIntent(
                        context,
                        appWidgetId,
                        slot,
                        "moveTask",
                        str(prefs, "od_id_$slot"),
                    ),
                )
            }

            if (anyRowShown) {
                views.setViewVisibility(R.id.hw_od_empty, View.GONE)
            } else {
                views.setViewVisibility(R.id.hw_od_empty, View.VISIBLE)
                views.setTextViewText(
                    R.id.hw_od_empty,
                    clip(str(prefs, "od_empty_text", "Nothing overdue. All clear."), 64),
                )
            }

            views.setTextViewText(
                R.id.hw_od_all,
                clip(str(prefs, "od_all_text", "Move all to Today"), 40),
            )
            views.setViewVisibility(
                R.id.hw_od_all,
                if (anyRowShown) View.VISIBLE else View.GONE,
            )
            views.setOnClickPendingIntent(
                R.id.hw_od_all,
                actionIntent(context, appWidgetId, 90, "moveAllTasks", "all"),
            )
            views.setOnClickPendingIntent(R.id.hw_od_root, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private companion object {
        const val ROWS = 3
        val rows = intArrayOf(R.id.hw_od_row0, R.id.hw_od_row1, R.id.hw_od_row2)
        val dividers = intArrayOf(R.id.hw_od_div0, R.id.hw_od_div1, R.id.hw_od_div2)
        val bars = intArrayOf(R.id.hw_od_bar0, R.id.hw_od_bar1, R.id.hw_od_bar2)
        val titles = intArrayOf(R.id.hw_od_title0, R.id.hw_od_title1, R.id.hw_od_title2)
        val subs = intArrayOf(R.id.hw_od_sub0, R.id.hw_od_sub1, R.id.hw_od_sub2)
        val moves = intArrayOf(R.id.hw_od_move0, R.id.hw_od_move1, R.id.hw_od_move2)
    }
}
