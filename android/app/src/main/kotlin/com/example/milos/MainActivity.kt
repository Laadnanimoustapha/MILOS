package com.example.milos

import com.example.milos.widgets.WidgetStore
import com.example.milos.widgets.WidgetUpdater
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter host activity, plus the home-widget bridge owned by this app.
 *
 * Channel "com.example.milos/home_widgets":
 *   pushData     {data: Map<String, String|Int|Boolean>}
 *                Writes the map into the widget preferences file and
 *                asks Android to redraw every MILOS widget.
 *   drainActions () -> String
 *                Returns (and clears) the queued widget taps:
 *                "action<SEP>arg" entries joined with ";".
 *
 * This replaces the home_widget plugin with ~40 lines owned here, so
 * the widget layer has no third-party build dependency to break.
 */
class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        )
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pushData" -> {
                    val data: Map<String, Any?>? = call.argument("data")
                    if (data != null) {
                        val editor = WidgetStore.prefs(this).edit()
                        for ((key, value) in data) {
                            when (value) {
                                is String -> editor.putString(key, value)
                                is Boolean -> editor.putBoolean(key, value)
                                is Number -> editor.putInt(key, value.toInt())
                                null -> editor.remove(key)
                                else -> editor.putString(key, value.toString())
                            }
                        }
                        editor.commit()
                        WidgetUpdater.updateAll(this)
                    }
                    result.success(null)
                }
                "drainActions" -> {
                    val prefs = WidgetStore.prefs(this)
                    val raw = WidgetStore.getString(prefs, WidgetStore.KEY_PENDING)
                    if (raw.isNotEmpty()) {
                        prefs.edit().putString(WidgetStore.KEY_PENDING, "").commit()
                    }
                    result.success(raw)
                }
                else -> result.notImplemented()
            }
        }
    }

    private companion object {
        const val CHANNEL = "com.example.milos/home_widgets"
    }
}
