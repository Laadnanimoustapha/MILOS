package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Color
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Tasks widget — up to three of today's tasks with a completion bar.
 *
 * Data contract (written by lib/widget_service.dart):
 *   tasks_label  String  header, e.g. "TODAY · 3 TASKS"
 *   tasks_rows   String  "|"-separated rows of "done|title|time|taskId"
 *   tasks_total  Int
 *   tasks_done   Int
 */
class TaskListWidget : MilosWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val data = widgetData(context)
        val label = str(data, "tasks_label", "TODAY")
        val raw = str(data, "tasks_rows")
        val total = num(data, "tasks_total")
        val done = num(data, "tasks_done")

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.w_task_list)

            views.removeAllViews(R.id.w_tl_rows)

            val rows = parseRows(raw).take(MAX_ROWS)
            if (rows.isEmpty()) {
                views.addView(
                    R.id.w_tl_rows,
                    RemoteViews(context.packageName, R.layout.w_row_task).apply {
                        setTextViewText(
                            R.id.w_row_title,
                            context.getString(R.string.w_empty_tasks),
                        )
                        setTextViewText(R.id.w_row_time, "")
                        setTextViewText(R.id.w_row_check, "")
                        setInt(
                            R.id.w_row_check,
                            "setTextColor",
                            Color.parseColor("#5E5A52"),
                        )
                    },
                )
            } else {
                rows.forEachIndexed { index, row ->
                    views.addView(R.id.w_tl_rows, rowViews(context, appWidgetId, index, row))
                }
            }

            // RemoteViews has no setViewScaleX, so the bar width is chosen from
            // a small set of pre-made fill drawables. The label carries the
            // exact counts either way.
            views.setTextViewText(R.id.w_tl_label, "$label · $done/$total")
            views.setInt(
                R.id.w_tl_fill,
                "setBackgroundResource",
                fillFor(done, total),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    /** Nearest supported fill level for the progress bar. */
    private fun fillFor(done: Int, total: Int): Int {
        if (total <= 0 || done <= 0) return R.drawable.w_fill_0
        val pct = (done * 100) / total
        return when {
            pct >= 75 -> R.drawable.w_fill_100
            pct >= 50 -> R.drawable.w_fill_75
            pct >= 25 -> R.drawable.w_fill_50
            else -> R.drawable.w_fill_25
        }
    }

    /** Rows are "§"-separated inside a "|"-separated list. */
    private fun parseRows(raw: String): List<Row> =
        raw.split("|")
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .map { it.split("§") }
            .filter { it.isNotEmpty() }
            .mapNotNull { parts ->
                val title = parts.getOrElse(1) { "" }.trim()
                if (title.isEmpty()) {
                    null
                } else {
                    Row(
                        done = parts.getOrElse(0) { "0" } == "1",
                        title = title,
                        time = parts.getOrElse(2) { "" },
                        taskId = parts.getOrElse(3) { "" },
                    )
                }
            }

    private fun rowViews(
        context: Context,
        appWidgetId: Int,
        index: Int,
        row: Row,
    ): RemoteViews = RemoteViews(context.packageName, R.layout.w_row_task).apply {
        setTextViewText(R.id.w_row_title, clipText(row.title, 28))
        setTextViewText(R.id.w_row_time, row.time)
        setTextViewText(R.id.w_row_check, if (row.done) "✓" else "")
        setInt(
            R.id.w_row_check,
            "setBackgroundResource",
            if (row.done) R.drawable.w_dot_done else R.drawable.w_dot_idle,
        )
        setInt(
            R.id.w_row_title,
            "setTextColor",
            if (row.done) Color.parseColor("#5E5A52") else Color.parseColor("#141414"),
        )

        val tap = if (row.taskId.isEmpty()) {
            openAppIntent(context, appWidgetId * 10 + index)
        } else {
            actionIntent(
                context,
                appWidgetId * 10 + index,
                "completeTask",
                row.taskId,
            )
        }
        setOnClickPendingIntent(R.id.w_row_title, tap)
    }

    private data class Row(
        val done: Boolean,
        val title: String,
        val time: String,
        val taskId: String,
    )

    private companion object {
        const val MAX_ROWS = 3
    }
}