package au.shelley.catch_log

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * What the TV review needs from Android (docs/tv-review.md).
 *
 * Channel "catch_log/review":
 *   findTvs            -> the Chromecasts on the Wi-Fi that have a screen: [{name, host, port}]
 *   cast               -> opens Google Home, whose "Cast my screen" reaches a Chromecast from any
 *                         phone (Samsung's own Smart View leaves Chromecasts out), or without it
 *                         Android's cast settings: "home", "settings" or "none"
 *   keepAwake {on}     -> keeps the screen on while the review is up
 *   speak {text}       -> [text] in the phone's own voice as a WAV, or null if it has none
 */
object ReviewChannel {
    private const val GOOGLE_HOME = "com.google.android.apps.chromecast.app"

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "catch_log/review").setMethodCallHandler { call, result ->
            when (call.method) {
                "findTvs" -> TvFinder(activity, result).start()
                "cast" -> {
                    val home = activity.packageManager.getLaunchIntentForPackage(GOOGLE_HOME)
                    result.success(
                        try {
                            activity.startActivity(home ?: Intent("android.settings.CAST_SETTINGS"))
                            if (home != null) "home" else "settings"
                        } catch (e: ActivityNotFoundException) {
                            "none"
                        }
                    )
                }
                "keepAwake" -> {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.argument<Boolean>("on") == true) activity.window.addFlags(flag)
                    else activity.window.clearFlags(flag)
                    result.success(null)
                }
                "speak" -> PhoneVoice.speak(activity, call.argument<String>("text") ?: "", result)
                else -> result.notImplemented()
            }
        }
    }
}
