package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Prayers widget (design 02-prayer-tracker): the five daily prayers
 * as tall pillars. Done = teal fill with a dark check glyph and
 * "+1" under the name for extra counts; the next pending prayer =
 * white with an ink outline and "next" under the name; the rest =
 * white with a soft "+" glyph. Tapping a whole pillar logs that
 * prayer: WidgetActionReceiver updates the pillar in the widget
 * immediately, and Dart applies the increment to HabitStore on the
 * next app open.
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
                val done = count > 0

                views.setTextViewText(names[slot], clip(name, 14))
                views.setInt(
                    names[slot],
                    "setTextColor",
                    color(context, if (done) R.color.hw_ink else R.color.hw_muted),
                )

                when {
                    done -> {
                        views.setInt(pillars[slot], "setBackgroundResource", R.drawable.hw_pillar_done)
                        views.setInt(glyphs[slot], "setBackgroundResource", R.drawable.hw_glyph_done)
                        views.setTextViewText(glyphs[slot], "✓")
                        views.setInt(glyphs[slot], "setTextColor", color(context, R.color.hw_ink))
                        views.setInt(extras[slot], "setTextColor", color(context, R.color.hw_ink))
                        views.setTextViewText(extras[slot], if (count > 1) "+${count - 1}" else "")
                    }
                    slot == nextIndex -> {
                        views.setInt(pillars[slot], "setBackgroundResource", R.drawable.hw_pillar_next)
                        views.setInt(glyphs[slot], "setBackgroundResource", R.drawable.hw_circle_soft)
                        views.setTextViewText(glyphs[slot], "+")
                        views.setInt(glyphs[slot], "setTextColor", color(context, R.color.hw_ink))
                        views.setInt(extras[slot], "setTextColor", color(context, R.color.hw_teal_ink))
                        views.setTextViewText(
                            extras[slot],
                            str(prefs, "pr_next_label", "next"),
                        )
                    }
                    else -> {
                        views.setInt(pillars[slot], "setBackgroundResource", R.drawable.hw_pillar_idle)
                        views.setInt(glyphs[slot], "setBackgroundResource", R.drawable.hw_circle_soft)
                        views.setTextViewText(glyphs[slot], "+")
                        views.setInt(glyphs[slot], "setTextColor", color(context, R.color.hw_teal_ink))
                        views.setInt(extras[slot], "setTextColor", color(context, R.color.hw_teal_ink))
                        views.setTextViewText(extras[slot], "")
                    }
                }

                views.setOnClickPendingIntent(
                    pillars[slot],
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
        val pillars = intArrayOf(
            R.id.hw_pr_p0, R.id.hw_pr_p1, R.id.hw_pr_p2, R.id.hw_pr_p3, R.id.hw_pr_p4,
        )
        val glyphs = intArrayOf(
            R.id.hw_pr_g0, R.id.hw_pr_g1, R.id.hw_pr_g2, R.id.hw_pr_g3, R.id.hw_pr_g4,
        )
        val names = intArrayOf(
            R.id.hw_pr_name0, R.id.hw_pr_name1, R.id.hw_pr_name2,
            R.id.hw_pr_name3, R.id.hw_pr_name4,
        )
        val extras = intArrayOf(
            R.id.hw_pr_extra0, R.id.hw_pr_extra1, R.id.hw_pr_extra2,
            R.id.hw_pr_extra3, R.id.hw_pr_extra4,
        )
    }
}
