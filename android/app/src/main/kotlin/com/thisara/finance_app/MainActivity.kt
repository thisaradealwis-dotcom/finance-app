package com.thisara.finance_app

import android.Manifest
import android.os.Build
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import java.io.ByteArrayOutputStream
import android.provider.CalendarContract
import android.provider.Telephony
import androidx.work.Constraints
import androidx.work.Data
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
    private val reminderRequestCode = 4102
    private val backupExportRequestCode = 4201
    private val backupImportRequestCode = 4202
    private var backupPendingResult: MethodChannel.Result? = null
    private var pendingBackupBytes: ByteArray? = null
    private var reminderPermissionResult: MethodChannel.Result? = null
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/backup")
            .setMethodCallHandler { call, result ->
                if (backupPendingResult != null) {
                    result.error("busy", "A backup file operation is already active", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "saveBackup" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName")
                        if (bytes == null || bytes.isEmpty() ||
                            bytes.size > 512 * 1024 * 1024 + 128 ||
                            fileName.isNullOrBlank()
                        ) {
                            result.error("invalid", "Invalid encrypted backup data", null)
                        } else {
                            pendingBackupBytes = bytes
                            backupPendingResult = result
                            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .setType("application/octet-stream")
                                .putExtra(Intent.EXTRA_TITLE, fileName)
                            try {
                                startActivityForResult(intent, backupExportRequestCode)
                            } catch (e: ActivityNotFoundException) {
                                pendingBackupBytes = null
                                backupPendingResult = null
                                result.error("no_file_picker", "No file picker is available", null)
                            }
                        }
                    }
                    "openBackup" -> {
                        backupPendingResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType("application/octet-stream")
                            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/octet-stream", "*/*"))
                        try {
                            startActivityForResult(intent, backupImportRequestCode)
                        } catch (e: ActivityNotFoundException) {
                            backupPendingResult = null
                            result.error("no_file_picker", "No file picker is available", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/reminders")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT < 33 ||
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else if (reminderPermissionResult != null) {
                            result.error("busy", "A notification permission request is already active", null)
                        } else {
                            reminderPermissionResult = result
                            requestPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                reminderRequestCode,
                            )
                        }
                    }
                    "schedule" -> {
                        val dueId = call.argument<String>("id")
                        val title = call.argument<String>("title")
                        val body = call.argument<String>("body")
                        val millis = call.argument<Number>("millis")?.toLong()
                        if (dueId.isNullOrBlank() || title.isNullOrBlank() ||
                            body.isNullOrBlank() || millis == null
                        ) {
                            result.error("invalid", "Invalid due reminder details", null)
                        } else {
                            val delay = (millis - System.currentTimeMillis()).coerceAtLeast(0L)
                            val request = OneTimeWorkRequestBuilder<DueReminderWorker>()
                                .setInitialDelay(delay, TimeUnit.MILLISECONDS)
                                .setInputData(
                                    Data.Builder()
                                        .putString("id", dueId)
                                        .putString("title", title.take(100))
                                        .putString("body", body.take(180))
                                        .build(),
                                )
                                .addTag("finance-due-reminder")
                                .build()
                            WorkManager.getInstance(applicationContext).enqueueUniqueWork(
                                "finance-due-$dueId",
                                ExistingWorkPolicy.REPLACE,
                                request,
                            )
                            result.success(null)
                        }
                    }
                    "cancel" -> {
                        val dueId = call.argument<String>("id")
                        if (dueId.isNullOrBlank()) {
                            result.error("invalid", "Missing due reminder ID", null)
                        } else {
                            WorkManager.getInstance(applicationContext)
                                .cancelUniqueWork("finance-due-$dueId")
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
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

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == backupExportRequestCode) {
            val result = backupPendingResult ?: return
            backupPendingResult = null
            val bytes = pendingBackupBytes
            pendingBackupBytes = null
            val uri: Uri? = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            try {
                if (bytes == null) throw IllegalStateException("Encrypted backup bytes are unavailable")
                val output = contentResolver.openOutputStream(uri, "wt")
                    ?: throw IllegalStateException("Could not open the selected backup destination")
                output.use { it.write(bytes) }
                result.success(mapOf("uri" to uri.toString()))
            } catch (e: Exception) {
                result.error("backup_write_failed", "Could not save the encrypted backup file", null)
            }
            return
        }
        if (requestCode == backupImportRequestCode) {
            val result = backupPendingResult ?: return
            backupPendingResult = null
            val uri: Uri? = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            try {
                val input = contentResolver.openInputStream(uri)
                    ?: throw IllegalStateException("Could not open the selected backup file")
                val output = ByteArrayOutputStream()
                input.use { stream ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0
                    while (true) {
                        val count = stream.read(buffer)
                        if (count < 0) break
                        total += count
                        if (total > 512 * 1024 * 1024 + 128) {
                            throw IllegalArgumentException("Backup file exceeds the supported size limit")
                        }
                        output.write(buffer, 0, count)
                    }
                }
                result.success(output.toByteArray())
            } catch (e: Exception) {
                result.error("backup_read_failed", "Could not read the selected backup file", null)
            }
            return
        }
    }

    override fun onRequestPermissionsResult(
        code: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(code, permissions, grantResults)
        if (code == reminderRequestCode) {
            val result = reminderPermissionResult ?: return
            reminderPermissionResult = null
            result.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            return
        }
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
