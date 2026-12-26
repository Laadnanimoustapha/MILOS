package com.example.milos.widgets

import android.content.Context
import android.graphics.Color
import android.widget.RemoteViews
import com.example.milos.R

/**
 * Builds one of the seven weekday circles used by both the streak widget and
 * the progress widget, so the two stay visually identical.
 */
object WidgetCells {

    private val LETTERS = charArrayOf('M', 'T', 'W', 'T', 'F', 'S', 'S')

    fun day(context: Context, index: Int, done: Int, isToday: Boolean): RemoteViews =
        RemoteViews(context.packageName, R.layout.w_cell_day).apply {
            val background = when {
                done > 0 -> R.drawable.w_dot_done
                isToday -> R.drawable.w_dot_today
                else -> R.drawable.w_dot_dark
            }
            setInt(R.id.w_d_dot, "setBackgroundResource", background)
            setTextViewText(
                R.id.w_d_dot,
                if (done > 0) "✓" else LETTERS[index.coerceIn(0, LETTERS.size - 1)].toString(),
            )
            setInt(
                R.id.w_d_dot,
                "setTextColor",
                if (done > 0 || isToday) Color.parseColor("#141414")
                else Color.parseColor("#A8A8A8"),
            )
        }
}