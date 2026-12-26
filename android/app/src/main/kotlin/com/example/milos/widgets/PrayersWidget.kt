package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Color
import android.widget.RemoteViews
import com.example.milos.R
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * Prayers widget — the five daily prayers as tappable circles.
 *
 * Data contract (lib/widget_service.dart):
 *   prayers_counts String  "1,2,0,0,0" — times prayed per prayer, in order
 *   prayers_label  String  header, e.g. "PRAYERS TODAY"
 *   prayers_next   String  "3/5"
 *   prayers_note   String  pending prayer names, or the all-done message
 *
 * Tapping circle N increments that prayer via the `incrementPrayer` action.
 */
class PrayersWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val data = HomeWidgetPlugin.getData(context)
        val counts = parseCounts(data.getString("prayers_counts").orFallback(""))
        val count = counts.count { it > 0 }

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.w_prayers)

            views.removeAllViews(R.id.w_pr_row)

            val names = context.resources.getStringArray(R.array.w_prayer_names)
            counts.forEachIndexed { index, value ->
                views.addView(R.id.w_pr_row, cell(context, appWidgetId, index, value, names))
            }

            views.setTextViewText(R.id.w_pr_count, "$count/$PRAYER_COUNT")
            views.setTextViewText(
                R.id.w_pr_next,
                clipText(data.getString("prayers_note").orFallback(""), 40),
            )

            // Tapping anywhere else opens the app.
            views.setOnClickPendingIntent(
                R.id.w_pr_row,
                openAppIntent(context, appWidgetId),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    private fun parseCounts(raw: String): List<Int> {
        val parts = raw.split(",").map { it.trim().toIntOrNull() ?: 0 }
        return List(PRAYER_COUNT) { parts.getOrElse(it) { 0 } }
    }

    private fun cell(
        context: Context,
        appWidgetId: Int,
        index: Int,
        count: Int,
        names: Array<String>,
    ): RemoteViews = RemoteViews(context.packageName, R.layout.w_cell_prayer).apply {
        val done = count > 0
        setTextViewText(R.id.w_p_dot, if (done) "✓" else "")
        setInt(
            R.id.w_p_dot,
            "setBackgroundResource",
            if (done) R.drawable.w_dot_done else R.drawable.w_dot_idle,
        )
        setInt(
            R.id.w_p_dot,
            "setTextColor",
            if (done) Color.parseColor("#141414") else Color.parseColor("#0A6B60"),
        )
        setTextViewText(
            R.id.w_p_name,
            names.getOrElse(index) { "" } + if (count > 1) " +${count - 1}" else "",
        )

        setOnClickPendingIntent(
            R.id.w_p_dot,
            actionIntent(
                context,
                appWidgetId * 10 + index,
                "incrementPrayer",
                "$index",
            ),
        )
    }

    private companion object {
        const val PRAYER_COUNT = 5
    }
}