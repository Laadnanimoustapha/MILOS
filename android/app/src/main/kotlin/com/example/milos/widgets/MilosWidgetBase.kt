package com.example.milos.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import com.example.milos.MainActivity

/**
 * Shared plumbing for the MILOS home screen widgets.
 *
 * Built from scratch from the designs in
 * "codegpt designe/07-widget-set.html". The Dart side
 * (lib/home_widgets.dart) pushes a flat map of strings/ints over a
 * MethodChannel; MainActivity writes it into the private
 * [WidgetStore.FILE] preferences file, and the providers here only
 * read it. No business logic lives in this layer.
 *
 * Every layout is static XML (fixed rows, cells and dots). Providers
 * only set text, backgrounds, visibility and click targets on those
 * fixed views, which keeps RemoteViews inflation in the launcher
 * process as simple and predictable as possible.
 */
object WidgetStore {
    const val FILE = "milos_home_widgets"
    const val KEY_PENDING = "pending_actions"

    /** Must match HomeWidgets.sep in Dart. */
    const val SEP = "§"

    fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun getString(prefs: SharedPreferences, key: String, fallback: String = ""): String =
        try {
            prefs.getString(key, null) ?: fallback
        } catch (e: ClassCastException) {
            fallback
        }

    fun getInt(prefs: SharedPreferences, key: String, fallback: Int = 0): Int =
        try {
            prefs.getInt(key, fallback)
        } catch (e: ClassCastException) {
            (prefs.all[key] as? Number)?.toInt() ?: fallback
        }
}

/** Asks Android to redraw every placed MILOS widget. */
object WidgetUpdater {
    private val PROVIDERS = listOf(
        NextUpWidget::class.java,
        TasksWidget::class.java,
        PrayersWidget::class.java,
        StreakWidget::class.java,
        SkillWidget::class.java,
        ProgressWidget::class.java,
        EveningWidget::class.java,
        OverdueWidget::class.java,
    )

    fun updateAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        for (providerClass in PROVIDERS) {
            val component = ComponentName(context, providerClass)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isNotEmpty()) {
                val intent = Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                    .setComponent(component)
                    .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
                context.sendBroadcast(intent)
            }
        }
    }
}

abstract class MilosWidgetProvider : AppWidgetProvider() {

    protected fun prefs(context: Context): SharedPreferences = WidgetStore.prefs(context)

    protected fun str(
        prefs: SharedPreferences,
        key: String,
        fallback: String = "",
    ): String = WidgetStore.getString(prefs, key, fallback)

    protected fun num(
        prefs: SharedPreferences,
        key: String,
        fallback: Int = 0,
    ): Int = WidgetStore.getInt(prefs, key, fallback)

    protected fun color(context: Context, resId: Int): Int =
        context.resources.getColor(resId, context.theme)

    /** Clips a label so it always fits its single widget line. */
    protected fun clip(text: String, max: Int): String =
        if (text.length <= max) text else text.take(max).trimEnd() + "…"

    /** PendingIntent that opens the Flutter app. */
    protected fun openAppIntent(context: Context, requestCode: Int): PendingIntent {
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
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
     * PendingIntent for a widget button tap (task check, prayer circle).
     * The request code mixes in the argument, so two taps with different
     * arguments never share a PendingIntent and its extras cannot go stale.
     */
    protected fun actionIntent(
        context: Context,
        widgetId: Int,
        slot: Int,
        action: String,
        arg: String,
    ): PendingIntent {
        val intent = Intent(context, WidgetActionReceiver::class.java)
            .putExtra("action", action)
            .putExtra("arg", arg)
        var code = widgetId
        code = 31 * code + slot
        code = 31 * code + action.hashCode()
        code = 31 * code + arg.hashCode()
        return PendingIntent.getBroadcast(
            context,
            code and Int.MAX_VALUE,
            intent,
            PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
