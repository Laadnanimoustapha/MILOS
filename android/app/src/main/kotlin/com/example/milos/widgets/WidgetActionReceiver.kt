package com.example.milos.widgets

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences

/**
 * Receives taps from widget buttons (a task check circle, a prayer
 * pillar, an overdue "Move to Today" pill) and applies them to the
 * widget snapshot immediately, so the widget visibly updates in place
 * even while MILOS is closed. The same tap is also queued in
 * [WidgetStore.KEY_PENDING]; lib/home_widgets.dart drains the queue on
 * the next foreground resume and applies it to the real stores, then
 * re-pushes a fresh snapshot. Entries are "action<SEP>arg" joined
 * with ";".
 */
class WidgetActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.getStringExtra("action") ?: return
        val arg = intent.getStringExtra("arg") ?: ""
        val prefs = WidgetStore.prefs(context)

        // Apply to the widget snapshot first: this is the visible,
        // immediate feedback inside the widget itself.
        val editor = prefs.edit()
        when (action) {
            "completeTask" -> applyCompleteTask(prefs, editor, arg)
            "incrementPrayer" -> applyIncrementPrayer(prefs, editor, arg)
            "moveTask" -> applyMoveTask(prefs, editor, arg)
            "moveAllTasks" -> applyMoveAllTasks(prefs, editor)
        }

        val queue = WidgetStore.getString(prefs, WidgetStore.KEY_PENDING)
        val entry = action + WidgetStore.SEP + arg
        editor.putString(
            WidgetStore.KEY_PENDING,
            if (queue.isEmpty()) entry else queue + ";" + entry,
        )
        editor.commit()

        WidgetUpdater.updateAll(context)
    }

    private fun applyCompleteTask(prefs: SharedPreferences, editor: SharedPreferences.Editor, arg: String) {
        if (arg.isEmpty()) return
        for (slot in 0 until TASK_ROWS) {
            if (WidgetStore.getString(prefs, "tk_id_$slot") == arg &&
                WidgetStore.getInt(prefs, "tk_done_$slot") == 0
            ) {
                editor.putInt("tk_done_$slot", 1)
                val total = WidgetStore.getInt(prefs, "tk_total")
                val done = WidgetStore.getInt(prefs, "tk_done_count")
                if (total > 0) {
                    editor.putInt("tk_done_count", done + 1)
                    editor.putInt("tk_pct", ((done + 1) * 100 / total).coerceIn(0, 100))
                }
                return
            }
        }
    }

    private fun applyIncrementPrayer(prefs: SharedPreferences, editor: SharedPreferences.Editor, arg: String) {
        val index = arg.toIntOrNull() ?: return
        if (index !in 0 until PRAYER_COUNT) return
        val next = WidgetStore.getInt(prefs, "pr_count_$index") + 1
        editor.putInt("pr_count_$index", next)
        var done = 0
        for (i in 0 until PRAYER_COUNT) {
            val count = if (i == index) next else WidgetStore.getInt(prefs, "pr_count_$i")
            if (count > 0) done++
        }
        editor.putInt("pr_pct", done * 100 / PRAYER_COUNT)
        editor.putString("pr_count_text", "$done / $PRAYER_COUNT")
    }

    private fun applyMoveTask(prefs: SharedPreferences, editor: SharedPreferences.Editor, arg: String) {
        if (arg.isEmpty()) return
        for (slot in 0 until OVERDUE_ROWS) {
            if (WidgetStore.getString(prefs, "od_id_$slot") == arg) {
                editor.putString("od_title_$slot", "")
                editor.putString("od_id_$slot", "")
                val total = WidgetStore.getInt(prefs, "od_total")
                if (total > 0) {
                    editor.putInt("od_total", total - 1)
                    editor.putString("od_count_text", "${total - 1}")
                }
                return
            }
        }
    }

    private fun applyMoveAllTasks(prefs: SharedPreferences, editor: SharedPreferences.Editor) {
        for (slot in 0 until OVERDUE_ROWS) {
            editor.putString("od_title_$slot", "")
            editor.putString("od_id_$slot", "")
        }
        editor.putInt("od_total", 0)
        editor.putString("od_count_text", "0")
    }

    private companion object {
        const val TASK_ROWS = 3
        const val PRAYER_COUNT = 5
        const val OVERDUE_ROWS = 3
    }
}
