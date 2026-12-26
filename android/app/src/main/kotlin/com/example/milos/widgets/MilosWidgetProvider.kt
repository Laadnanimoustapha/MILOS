package com.example.milos.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import com.example.milos.MainActivity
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
        /** Delimiter for the pending-action queue; must match Dart. */
        const val SEP = "§"

        /** String fallback helper, so a widget never renders blank. */
        fun String?.orFallback(fallback: String): String =
            if (this.isNullOrBlank()) fallback else this

        /** Clips a label to [max] characters for single-line widget text. */
        fun clipText(text: String, max: Int): String =
            if (text.length <= max) text else text.take(max).trimEnd() + '\u2026'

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
                .putStringArrayListExtra(
                    "args",
                    ArrayList(args.toList()),
                )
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

    /**
     * Reads a string from the widget bucket with a fallback. Uses the
     * two-argument SharedPreferences.getString, which is the overload that
     * accepts a default value.
     */
    protected fun str(
        data: android.content.SharedPreferences,
        key: String,
        fallback: String = "",
    ): String = data.getString(key, fallback).orFallback(fallback)

    /** Reads an int from the widget bucket with a fallback. */
    protected fun num(
        data: android.content.SharedPreferences,
        key: String,
        fallback: Int = 0,
    ): Int = data.getInt(key, fallback)
}