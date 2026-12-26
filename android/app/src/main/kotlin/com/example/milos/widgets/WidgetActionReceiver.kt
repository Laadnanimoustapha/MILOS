package com.example.milos.widgets

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Receives taps from widget buttons (a task check circle, a prayer
 * circle) and queues them in the widget preferences file.
 *
 * The widget process cannot run Dart, so the queue is drained by
 * lib/home_widgets.dart the next time MILOS is in the foreground,
 * which applies the action to the real stores and re-pushes data.
 * Entries are "action<SEP>arg" joined with ";".
 */
class WidgetActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.getStringExtra("action") ?: return
        val arg = intent.getStringExtra("arg") ?: ""
        val prefs = WidgetStore.prefs(context)
        val queue = WidgetStore.getString(prefs, WidgetStore.KEY_PENDING)
        val entry = action + WidgetStore.SEP + arg
        prefs.edit()
            .putString(
                WidgetStore.KEY_PENDING,
                if (queue.isEmpty()) entry else queue + ";" + entry,
            )
            .commit()
    }
}
