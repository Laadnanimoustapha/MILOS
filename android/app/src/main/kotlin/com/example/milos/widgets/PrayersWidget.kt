package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Prayers widget (design phone 03): the five daily prayers as circles.
 * Done = teal with a check, next due = ink ring, otherwise idle.
 * Tapping any circle queues an "incrementPrayer" action with its index
 * (extra counts beyond the first are shown as "+1" by the name).
 *
 * Keys (written by lib/home_widgets.dart):
 *   pr_header, pr_count_text, pr_caption, pr_pct (Int)
 *   pr_name_N, pr_count_N (Int) for N in 0..4
 */
class PrayersWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        val counts = IntArray(COUNT) { num(prefs, "pr_count_$it") }
        val nextIndex = counts.indexOfFirst { it == 0 }

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_prayers)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "pr_header").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_pr_header, it)
            }
            views.setTextViewText(
                R.id.hw_pr_count,
                str(prefs, "pr_count_text", "${counts.count { it > 0 }} / $COUNT"),
            )

            for (slot in 0 until COUNT) {
                val count = counts[slot]
                val name = str(prefs, "pr_name_$slot")
                views.setTextViewText(
                    names[slot],
                    name + if (count > 1) " +${count - 1}" else "",
                )
                when {
                    count > 0 -> {
                        views.setInt(dots[slot], "setBackgroundResource", R.drawable.hw_circle_done)
                        views.setTextViewText(dots[slot], "✓")
                        views.setInt(dots[slot], "setTextColor", color(context, R.color.hw_ink))
                    }
                    slot == nextIndex -> {
                        views.setInt(dots[slot], "setBackgroundResource", R.drawable.hw_circle_next)
                        views.setTextViewText(dots[slot], "+")
                        views.setInt(dots[slot], "setTextColor", color(context, R.color.hw_ink))
                    }
                    else -> {
                        views.setInt(dots[slot], "setBackgroundResource", R.drawable.hw_circle_idle)
                        views.setTextViewText(dots[slot], "+")
                        views.setInt(dots[slot], "setTextColor", color(context, R.color.hw_teal_ink))
                    }
                }
                views.setOnClickPendingIntent(
                    dots[slot],
                    actionIntent(context, appWidgetId, slot, "incrementPrayer", "$slot"),
                )
            }

            views.setProgressBar(
                R.id.hw_pr_bar,
                100,
                num(prefs, "pr_pct").coerceIn(0, 100),
                false,
            )
            views.setTextViewText(R.id.hw_pr_caption, clip(str(prefs, "pr_caption"), 76))
            views.setOnClickPendingIntent(R.id.hw_pr_root, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private companion object {
        const val COUNT = 5
        val dots = intArrayOf(
            R.id.hw_pr_dot0, R.id.hw_pr_dot1, R.id.hw_pr_dot2, R.id.hw_pr_dot3, R.id.hw_pr_dot4,
        )
        val names = intArrayOf(
            R.id.hw_pr_name0, R.id.hw_pr_name1, R.id.hw_pr_name2, R.id.hw_pr_name3, R.id.hw_pr_name4,
        )
    }
}
