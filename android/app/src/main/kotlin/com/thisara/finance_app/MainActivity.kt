package com.thisara.finance_app

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.CalendarContract
import android.provider.Telephony
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterActivity
import java.util.concurrent.TimeUnit
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Reads SMS and statement files when the Dart side asks for it. */
class MainActivity : FlutterActivity() {
    private val requestCode = 4101
    private var waiting: MethodChannel.Result? = null
    private var sinceMillis = 0L
    private var untilExclusiveMillis = Long.MAX_VALUE
    private val pickCode = 4102
    private var picking: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PDFBoxResourceLoader.init(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/pdf")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> pick(result)
                    "text" -> text(call.argument<String>("password") ?: "", result)
                    "forget" -> {
                        picked().delete()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Off unless the user turns it on.
        applyWeeklyScan()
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
                if (call.method == "weekly") {
                    result.success(weeklyOn())
                } else if (call.method == "setWeekly") {
                    settings().edit().putBoolean("weeklyScan", call.arguments == true).apply()
                    applyWeeklyScan()
                    result.success(null)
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

    private fun settings() = getSharedPreferences("finance", MODE_PRIVATE)

    private fun weeklyOn() = settings().getBoolean("weeklyScan", false)

    private fun applyWeeklyScan() {
        val manager = WorkManager.getInstance(applicationContext)
        if (!weeklyOn()) {
            manager.cancelUniqueWork("finance-weekly-sms-scan")
            return
        }
        val work = PeriodicWorkRequestBuilder<WeeklySmsWorker>(7, TimeUnit.DAYS)
            .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build())
            .build()
        manager.enqueueUniquePeriodicWork(
            "finance-weekly-sms-scan", ExistingPeriodicWorkPolicy.KEEP, work,
        )
    }

    /** A private copy of the chosen statement, removed after it is read. */
    private fun picked() = File(cacheDir, "statement.pdf")

    /** Android's own file chooser, so no storage permission is needed. */
    private fun pick(result: MethodChannel.Result) {
        if (picking != null) {
            result.error("busy", "Already choosing a file", null)
            return
        }
        picking = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/pdf")
        try {
            startActivityForResult(intent, pickCode)
        } catch (e: ActivityNotFoundException) {
            picking = null
            result.error("failed", "No file chooser on this phone", null)
        }
    }

    override fun onActivityResult(code: Int, resultCode: Int, data: Intent?) {
        if (code != pickCode) {
            super.onActivityResult(code, resultCode, data)
            return
        }
        val result = picking ?: return
        picking = null
        val uri: Uri? = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        try {
            val source = contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("The file could not be opened")
            source.use { input -> picked().outputStream().use { input.copyTo(it) } }
            result.success(true)
        } catch (e: Exception) {
            result.error("failed", e.message, null)
        }
    }

    /** Reading a PDF is slow, so it runs away from the screen's thread. */
    private fun text(password: String, result: MethodChannel.Result) {
        Thread {
            try {
                val text = PDDocument.load(picked(), password).use { document ->
                    PDFTextStripper().apply { sortByPosition = true }.getText(document)
                }
                runOnUiThread { result.success(text) }
            } catch (e: InvalidPasswordException) {
                runOnUiThread { result.error("password", "Password needed", null) }
            } catch (e: Throwable) {
                runOnUiThread { result.error("failed", e.message, null) }
            }
        }.start()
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
