// SPDX-License-Identifier: AGPL-3.0-or-later
package app.messenger

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Shows and withdraws notices for `ChannelNotices` in the app. It decides nothing, and it logs nothing. */
class SystemNotices(private val activity: Activity) {
    private val manager = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private var channel: MethodChannel? = null
    private var waiting: String? = null
    private var isHeard = false
    private var asking: MethodChannel.Result? = null

    fun connect(messenger: BinaryMessenger) {
        isHeard = false
        channel = MethodChannel(messenger, "app/notices").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        isHeard = true
                        result.success(waiting)
                        waiting = null
                    }
                    "permission" -> result.success(permission())
                    "ask" -> ask(result)
                    "settings" -> {
                        openSettings()
                        result.success(null)
                    }
                    "show" -> {
                        show(call)
                        result.success(null)
                    }
                    "withdraw" -> {
                        manager.cancel(call.arguments as? String, NUMBER)
                        result.success(null)
                    }
                    "withdrawAll" -> {
                        manager.cancelAll()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Takes the click on a notice. Whatever another app puts here is unknown to the app and opens nothing. */
    fun open(intent: Intent?) {
        if (intent?.action != ACTION) return
        // Out of the list of recent apps: this click was long ago.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val id = intent.data?.schemeSpecificPart ?: return
        if (isHeard) channel?.invokeMethod("open", id) else waiting = id
    }

    private fun hasRight() = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
        activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    /** Android does not say whether somebody was asked before; the app remembers that. */
    private fun permission(): String {
        if (!hasRight()) return "open"
        val isShown = manager.areNotificationsEnabled() && (
            Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
            )
        return if (isShown) "granted" else "refused"
    }

    private fun ask(result: MethodChannel.Result) {
        if (hasRight() || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return result.success(permission())
        asking?.success("open")
        asking = result
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST)
    }

    fun onAnswer(request: Int) {
        if (request != REQUEST) return
        asking?.success(if (hasRight()) permission() else "refused")
        asking = null
    }

    private fun openSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null))
        }
        try {
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            // Some devices have no such page.
        }
    }

    private fun show(call: MethodCall) {
        val id = call.argument<String>("id") ?: return
        val alert = call.argument<String>("alert")
        // It was put away.
        if (alert == "update" && manager.activeNotifications.none { it.tag == id }) return
        val builder = builder(call.argument<String>("kind") ?: "")
            .setContentTitle(call.argument<String>("title"))
            // What a locked screen may show.
            .setPublicVersion(
                builder("").setContentTitle(call.argument<String>("plain")).build(),
            )
            .setContentIntent(click(id))
            .setAutoCancel(true)
        val text = call.argument<String>("text")
        if (!text.isNullOrEmpty()) builder.setContentText(text).setStyle(Notification.BigTextStyle().bigText(text))
        if (alert != "loud") {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                // Only the head of its group could make a sound, and there is none.
                builder.setGroup("quiet").setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
            } else {
                @Suppress("DEPRECATION")
                builder.setDefaults(0).setPriority(Notification.PRIORITY_LOW)
            }
        }
        manager.notify(id, NUMBER, builder.build())
    }

    private fun builder(kind: String): Notification.Builder {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (kind.isNotEmpty()) {
                // Again each time, because the language may have changed.
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL, kind, NotificationManager.IMPORTANCE_HIGH),
                )
            }
            Notification.Builder(activity, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(activity)
                .setDefaults(Notification.DEFAULT_SOUND)
                .setPriority(Notification.PRIORITY_HIGH)
        }
        return builder
            .setSmallIcon(R.drawable.ic_notice)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
    }

    private fun click(id: String): PendingIntent = PendingIntent.getActivity(
        activity,
        0,
        // The address tells the clicks on several notices apart.
        Intent(ACTION, Uri.fromParts("notice", id, null), activity, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private companion object {
        const val ACTION = "app.messenger.NOTICE"
        const val CHANNEL = "messages"
        const val NUMBER = 1
        const val REQUEST = 7301
    }
}
