package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Streak widget (design phone 04, ink panel): flame tile, big count,
 * this-week bar and the seven day dots. Today keeps the ink ring;
 * done days are teal with a check.
 *
 * Keys (written by lib/home_widgets.dart):
 *   sk_header, sk_count (Int), sk_best_text,
 *   sk_pct (Int: count as a share of the best streak, 0..100),
 *   sk_today (Int 0=Mon..6=Sun), sk_day_N (Int 0/1) for N in 0..6
 */
class StreakWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val prefs = prefs(context)
        val today = num(prefs, "sk_today", -1)

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.hw_streak)
            val open = openAppIntent(context, appWidgetId)

            str(prefs, "sk_header").takeIf { it.isNotEmpty() }?.let {
                views.setTextViewText(R.id.hw_sk_header, it)
            }
            views.setTextViewText(R.id.hw_sk_count, num(prefs, "sk_count").toString())

            val best = str(prefs, "sk_best_text")
            if (best.isEmpty()) {
                views.setViewVisibility(R.id.hw_sk_best, android.view.View.GONE)
            } else {
                views.setViewVisibility(R.id.hw_sk_best, android.view.View.VISIBLE)
                views.setTextViewText(R.id.hw_sk_best, clip(best, 56))
            }

            for (slot in 0 until DAYS) {
                val done = num(prefs, "sk_day_$slot") != 0
                when {
                    done -> {
                        views.setInt(dots[slot], "setBackgroundResource", R.drawable.hw_circle_done)
                        views.setTextViewText(dots[slot], "✓")
                        views.setInt(dots[slot], "setTextColor", color(context, R.color.hw_ink))
                    }
                    slot == today -> {
                        views.setInt(dots[slot], "setBackgroundResource", R.drawable.hw_circle_next)
                        views.setTextViewText(dots[slot], LETTERS[slot])
                        views.setInt(dots[slot], "setTextColor", color(context, R.color.hw_ink))
                    }
                    else -> {
                        views.setInt(dots[slot], "setBackgroundResource", R.drawable.hw_circle_dark)
                        views.setTextViewText(dots[slot], LETTERS[slot])
                        views.setInt(dots[slot], "setTextColor", color(context, R.color.hw_on_dark))
                    }
                }
            }

            views.setProgressBar(
                R.id.hw_sk_bar,
                100,
                num(prefs, "sk_pct").coerceIn(0, 100),
                false,
            )
            views.setOnClickPendingIntent(R.id.hw_sk_root, open)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private companion object {
        const val DAYS = 7
        val LETTERS = arrayOf("M", "T", "W", "T", "F", "S", "S")
        val dots = intArrayOf(
            R.id.hw_sk_dot0, R.id.hw_sk_dot1, R.id.hw_sk_dot2, R.id.hw_sk_dot3,
            R.id.hw_sk_dot4, R.id.hw_sk_dot5, R.id.hw_sk_dot6,
        )
    }
}
