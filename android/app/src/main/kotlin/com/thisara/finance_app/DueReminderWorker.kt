package com.thisara.finance_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import androidx.work.Worker
import androidx.work.WorkerParameters

/** Shows one bill reminder. It makes no network or database calls. */
class DueReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val context = applicationContext
        val key = inputData.getString("key") ?: return Result.success()
        val title = inputData.getString("title") ?: return Result.success()
        var body = inputData.getString("body") ?: return Result.success()
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!manager.areNotificationsEnabled()) return Result.success()

        // With the app lock on, names and amounts stay off the lock screen.
        val locked = context.getSharedPreferences("finance", Context.MODE_PRIVATE)
            .getBoolean("appLock", false)
        if (locked) body = "Open My Finance to see it."

        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Bill reminders", NotificationManager.IMPORTANCE_DEFAULT),
            )
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
            builder.setContentIntent(
                PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE),
            )
        }
        manager.notify(
            key.substringBefore('|').hashCode(),
            builder
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .build(),
        )
        return Result.success()
    }

    companion object {
        private const val CHANNEL = "bill_reminders"
    }
}
