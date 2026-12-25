package com.example.milos.widgets

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * Receives widget button taps (DONE on a task, a prayer circle) and queues
 * them into the home_widget data bucket.
 *
 * The queue is drained by Dart on the next resume via
 * WidgetService.drainPendingActions(), so a tap made while MILOS is closed is
 * still applied once the app opens. This avoids depending on the Dart isolate
 * being alive, which it is not when the app has been killed.
 */
class MilosWidgetActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.getStringExtra("widget_action") ?: return
        val args = intent.getStringArrayListExtra("args") ?: arrayListOf()

        val data = HomeWidgetPlugin.getData(context)
        val queue = data.getString("pending_actions").orEmpty()
        val entry = listOf(action, args.joinToString(SEP)).joinToString(SEP)

        data.edit()
            .putString(
                "pending_actions",
                if (queue.isEmpty()) entry else "$queue;$entry",
            )
            .apply()
    }

    private companion object {
        /** Must match WidgetService.pendingActionSep in Dart. */
        const val SEP = "§"
    }
}