package com.thisara.finance_app

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.CalendarContract
import android.provider.Telephony
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import io.flutter.embedding.android.FlutterActivity
import java.util.concurrent.TimeUnit
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Reads the SMS inbox when the Dart side asks for it. */
class MainActivity : FlutterActivity() {
    private val requestCode = 4101
    private var waiting: MethodChannel.Result? = null
    private var sinceMillis = 0L
    private var untilExclusiveMillis = Long.MAX_VALUE

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val weeklyWork = PeriodicWorkRequestBuilder<WeeklySmsWorker>(7, TimeUnit.DAYS)
            .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build())
            .build()
        WorkManager.getInstance(applicationContext).enqueueUniquePeriodicWork(
            "finance-weekly-sms-scan", ExistingPeriodicWorkPolicy.KEEP, weeklyWork,
        )
        // Opens the calendar's own "new event" screen, so no permission is needed.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/calendar")
            .setMethodCallHandler { call, result ->
                if (call.method != "add") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val begin = (call.argument<Number>("millis") ?: 0).toLong()
                val intent = Intent(Intent.ACTION_INSERT)
                    .setData(CalendarContract.Events.CONTENT_URI)
                    .putExtra(CalendarContract.Events.TITLE, call.argument<String>("title"))
                    .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, begin)
                    .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, begin + 30 * 60 * 1000)
                try {
                    startActivity(intent)
                    result.success(null)
                } catch (e: ActivityNotFoundException) {
                    result.error("no_calendar", e.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/sms")
            .setMethodCallHandler { call, result ->
                if (call.method == "setDatabaseKey") {
                    try {
                        DeviceDbKeyStore.save(applicationContext, call.argument<String>("key") ?: "")
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("key_store_failed", "Could not protect the database key", null)
                    }
                } else if (call.method == "runBackgroundNow") {
                    val immediateWork = OneTimeWorkRequestBuilder<WeeklySmsWorker>().build()
                    WorkManager.getInstance(applicationContext).enqueueUniqueWork(
                        "finance-weekly-sms-manual-test",
                        ExistingWorkPolicy.REPLACE,
                        immediateWork,
                    )
                    result.success(null)
                } else if (call.method != "read") {
                    result.notImplemented()
                } else if (waiting != null) {
                    result.error("busy", "Already reading", null)
                } else {
                    sinceMillis = (call.argument<Number>("since") ?: 0).toLong()
                    untilExclusiveMillis = (call.argument<Number>("until") ?: Long.MAX_VALUE).toLong()
                    if (checkSelfPermission(Manifest.permission.READ_SMS) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        read(result)
                    } else {
                        waiting = result
                        requestPermissions(arrayOf(Manifest.permission.READ_SMS), requestCode)
                    }
                }
            }
    }

    override fun onRequestPermissionsResult(
        code: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(code, permissions, grantResults)
        if (code != requestCode) return
        val result = waiting ?: return
        waiting = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            read(result)
        } else {
            result.error("denied", "SMS permission was not given", null)
        }
    }

    private fun read(result: MethodChannel.Result) {
        try {
            val messages = mutableListOf<Map<String, Any>>()
            contentResolver.query(
                Telephony.Sms.Inbox.CONTENT_URI,
                arrayOf(Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
                "${Telephony.Sms.DATE} >= ? AND ${Telephony.Sms.DATE} < ?",
                arrayOf(sinceMillis.toString(), untilExclusiveMillis.toString()),
                "${Telephony.Sms.DATE} DESC",
            )?.use { cursor ->
                while (cursor.moveToNext() && messages.size < 3000) {
                    messages.add(
                        mapOf(
                            "sender" to (cursor.getString(0) ?: ""),
                            "body" to (cursor.getString(1) ?: ""),
                            "date" to cursor.getLong(2),
                        )
                    )
                }
            }
            result.success(messages)
        } catch (e: Exception) {
            result.error("failed", e.message, null)
        }
    }
}
