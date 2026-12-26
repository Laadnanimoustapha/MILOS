package com.example.milos.widgets

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Color
import android.widget.RemoteViews
import com.example.milos.R
import es.antonborri.home_widget.HomeWidgetPlugin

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
        val data = HomeWidgetPlugin.getData(context)
        val label = data.getString("tasks_label").orFallback("TODAY")
        val raw = data.getString("tasks_rows").orFallback("")
        val total = data.getInt("tasks_total", 0)
        val done = data.getInt("tasks_done", 0)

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

            views.setViewScaleX(
                R.id.w_tl_fill,
                if (total <= 0) 0.02f else (done.toFloat() / total).coerceIn(0.02f, 1f),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    /** "1|Title|9:00|42" -> Row. Malformed rows are skipped, never crash. */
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