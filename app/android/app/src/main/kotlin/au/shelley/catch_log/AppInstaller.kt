package au.shelley.catch_log

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The app updating itself (docs/releases.md, "App updates"). Dart downloads
 * and checks the APK; this hands it to Android's PackageInstaller. Android
 * itself refuses an APK signed with any key other than the installed app's.
 *
 * Channel "catch_log/installer":
 *   info                -> {versionCode, versionName, sdk, canInstall}
 *   openInstallSettings -> opens "Install unknown apps" for this app
 *   install {path}      -> starts the install; the result comes back as an
 *                          "installStatus" call {status, message}
 *   openUrl {url}       -> opens a web page in the browser
 */
object AppInstaller {
    private const val CHANNEL = "catch_log/installer"
    private const val ACTION_STATUS = "au.shelley.catch_log.INSTALL_STATUS"

    private var activity: Activity? = null
    private var channel: MethodChannel? = null

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "info" -> result.success(info(activity))
                    "openInstallSettings" -> {
                        activity.startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:${activity.packageName}")
                            )
                        )
                        result.success(null)
                    }
                    "install" -> {
                        install(activity, call.argument<String>("path")!!)
                        result.success(null)
                    }
                    "openUrl" -> {
                        activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url")!!)))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("installer", e.message ?: e.toString(), null)
            }
        }
    }

    fun detach(activity: Activity) {
        if (this.activity === activity) {
            this.activity = null
            channel?.setMethodCallHandler(null)
            channel = null
        }
    }

    private fun info(ctx: Context): Map<String, Any?> {
        val pm = ctx.packageManager
        val pi = pm.getPackageInfo(ctx.packageName, 0)
        @Suppress("DEPRECATION")
        val code = if (Build.VERSION.SDK_INT >= 28) pi.longVersionCode else pi.versionCode.toLong()
        return mapOf(
            "versionCode" to code,
            "versionName" to pi.versionName,
            "sdk" to Build.VERSION.SDK_INT,
            "canInstall" to pm.canRequestPackageInstalls(),
        )
    }

    private fun install(ctx: Context, path: String) {
        val file = File(path)
        val installer = ctx.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(ctx.packageName)
        params.setSize(file.length())
        if (Build.VERSION.SDK_INT >= 31) {
            // Once this app installed itself, Android 12+ may skip the
            // confirmation screen. If it can't, it asks as usual.
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            file.inputStream().use { input ->
                session.openWrite("catch-log.apk", 0, file.length()).use { out ->
                    input.copyTo(out)
                    session.fsync(out)
                }
            }
            val intent = Intent(ctx, InstallStatusReceiver::class.java).setAction(ACTION_STATUS)
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val pending = PendingIntent.getBroadcast(ctx, id, intent, flags)
            session.commit(pending.intentSender)
        }
    }

    /** Called by [InstallStatusReceiver]. */
    fun onStatus(ctx: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            val confirm = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_INTENT)
            }
            if (confirm != null) {
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                (activity ?: ctx).startActivity(confirm)
            }
        }
        val name = when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> "confirm"
            PackageInstaller.STATUS_SUCCESS -> "success"
            PackageInstaller.STATUS_FAILURE_ABORTED -> "cancelled"
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "conflict" // e.g. signed with another key
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "incompatible"
            PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
            else -> "failed"
        }
        channel?.invokeMethod("installStatus", mapOf("status" to name, "message" to message))
    }
}

class InstallStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = AppInstaller.onStatus(context, intent)
}
