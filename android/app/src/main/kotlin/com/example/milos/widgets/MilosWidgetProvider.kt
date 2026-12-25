package com.example.milos

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * Shared plumbing for the MILOS home screen widgets.
 *
 * Data contract: the Dart side writes plain values into the home_widget
 * SharedPreferences bucket (see lib/widget_service.dart). The providers here
 * only READ that bucket — they never touch TaskStore or HabitStore directly,
 * which keeps the native layer free of business logic.
 */
abstract class MilosWidgetProvider : AppWidgetProvider() {

    companion object {
        /** Opens the Flutter app from a widget tap. */
        fun openAppIntent(context: Context, requestCode: Int): PendingIntent {
            val launch = context.packageManager
                .getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            launch.action = Intent.ACTION_MAIN
            launch.addCategory(Intent.CATEGORY_LAUNCHER)
            launch.flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
            return PendingIntent.getActivity(
                context,
                requestCode,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /**
         * Fires a broadcast the Dart side listens for, so a widget tap can run
         * real app logic (mark a prayer done, complete a task) instead of only
         * launching the UI.
         */
        fun actionIntent(
            context: Context,
            requestCode: Int,
            action: String,
            vararg args: String,
        ): PendingIntent {
            val intent = Intent("${context.packageName}.MILOS_WIDGET_ACTION")
                .setPackage(context.packageName)
                .setAction(action)
                .putExtra("widget_action", action)
                .putStringArrayListExtra("args", args.toList())
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }

    protected fun widgetData(context: Context) = HomeWidgetPlugin.getData(context)

    protected fun manager(context: Context) = AppWidgetManager.getInstance(context)

    /** Safe string read with a fallback so a widget never renders blank. */
    protected fun String?.orDefault(fallback: String) =
        if (this.isNullOrBlank()) fallback else this

    /** Trims to [max] characters on a word boundary where possible. */
    protected fun clip(text: String, max: Int): String =
        if (text.length <= max) text else text.take(max).trimEnd() + "…"

    protected fun refreshAll(context: Context) {
        val manager = manager(context)
        val ids = manager.getAppWidgetIds(
            android.content.ComponentName(context, javaClass),
        )
        if (ids.isNotEmpty()) onUpdate(context, manager, ids)
    }
}