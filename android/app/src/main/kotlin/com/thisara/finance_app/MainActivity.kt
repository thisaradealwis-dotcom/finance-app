package com.thisara.finance_app

import android.Manifest
import android.content.ActivityNotFoundException
import android.app.KeyguardManager
import android.content.ClipData
import android.content.ClipboardManager
import android.os.Build
import android.os.PersistableBundle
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
import androidx.work.workDataOf
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.text.PDFTextStripper
import org.json.JSONObject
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
    private val unlockCode = 4103
    private var unlocking: MethodChannel.Result? = null
    @Volatile private var smsStagingSessionUnlocked = false
    private var smsStagingPausedAt = 0L
    private val saveCode = 4104
    private val openCode = 4105
    private val notifyCode = 4106
    private var notifying: MethodChannel.Result? = null
    private var saving: MethodChannel.Result? = null
    private var savingText = ""
    private var opening: MethodChannel.Result? = null
    private var savingBills: List<String>? = null
    private var savingBillDir = ""
    private var openingBundle = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        smsStagingSessionUnlocked = !settings().getBoolean("appLock", false)
        PDFBoxResourceLoader.init(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/database")
            .setMethodCallHandler { call, result ->
                if (call.method != "key") {
                    result.notImplemented()
                } else {
                    try {
                        result.success(DatabaseKey.get(applicationContext))
                    } catch (error: Exception) {
                        result.error("database_key", error.message, null)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/lock")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "state" -> result.success(
                        mapOf("secure" to keyguard().isDeviceSecure,
                              "on" to settings().getBoolean("appLock", false)),
                    )
                    "set" -> {
                        // Written at once: a closed app must not forget that it is locked.
                        val enabled = call.arguments == true
                        settings().edit().putBoolean("appLock", enabled).commit()
                        smsStagingSessionUnlocked = !enabled
                        hideInRecents()
                        result.success(null)
                    }
                    "unlock" -> unlock(result)
                    "copy" -> {
                        copyPrivately(call.arguments as String)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        hideInRecents()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> saveFile(
                        call.argument<String>("name") ?: "finance-backup.json",
                        call.argument<String>("text") ?: "",
                        result,
                    )
                    "open" -> openFile(result)
                    "saveBackup" -> {
                        savingBills = call.argument<List<String>>("bills") ?: emptyList()
                        savingBillDir = call.argument<String>("billDir") ?: ""
                        saveFile(
                            call.argument<String>("name") ?: "finance-backup.zip",
                            call.argument<String>("text") ?: "",
                            result,
                            "application/zip",
                        )
                    }
                    "openBackup" -> {
                        openingBundle = true
                        openFile(result)
                    }
                    "keepBills" -> keepBills(call.arguments as String, result)
                    "lastSaved" -> result.success(settings().getLong("lastBackup", 0L))
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/reminders")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "allowed" -> result.success(notificationsOn())
                    "allow" -> allowNotifications(result)
                    "sync" -> {
                        @Suppress("UNCHECKED_CAST")
                        syncReminders(call.arguments as List<Map<String, Any>>)
                        result.success(null)
                    }
                    "test" -> {
                        schedule("test|now", "Test reminder", "Bill reminders work on this phone.", 5000)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/pdf")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> pick(result)
                    "text" -> text(
                        call.argument<String>("password") ?: "",
                        call.argument<Boolean>("remember") == true,
                        result,
                    )
                    "savedPasswords" -> result.success(StatementPasswords(applicationContext).count())
                    "forgetPasswords" -> {
                        StatementPasswords(applicationContext).clear()
                        result.success(null)
                    }
                    "forget" -> {
                        picked().delete()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Off unless the user turns it on.
        applyWeeklyScan()
        registerSmsStagingChannel(flutterEngine)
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
                } else if (call.method == "weeklyLastRun") {
                    result.success(settings().getLong("weeklyLastRun", 0L))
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

    /** Decrypts staged SMS only in the foreground app process. */
    private fun readStagedSms(): List<Map<String, Any>> {
        val directory = File(noBackupFilesDir, WeeklySmsWorker.STAGING_DIRECTORY)
        val files = directory.listFiles()
            ?.filter { it.isFile && it.name.endsWith(".smsx") }
            ?.sortedBy { it.name }
            ?: emptyList()
        return files.map { file ->
            val plaintext = SmsStagingCrypto.decrypt(file.readBytes(), SmsStagingCrypto.privateKey())
            val item = JSONObject(String(plaintext, Charsets.UTF_8))
            val id = item.getString("id")
            require(id.matches(Regex("[a-f0-9]{32}")) && file.name == "$id.smsx") {
                "Invalid staged SMS identifier."
            }
            require(item.getInt("version") == 1) { "Unsupported staged SMS version." }
            val sender = item.getString("sender")
            val body = item.getString("body")
            val receivedAt = item.getLong("receivedAt")
            require(sender.isNotBlank() && body.isNotBlank() && receivedAt > 0) {
                "Invalid staged SMS fields."
            }
            mapOf("id" to id, "sender" to sender, "body" to body, "date" to receivedAt)
        }
    }

    private fun completeStagedSms(ids: List<String>) {
        val directory = File(noBackupFilesDir, WeeklySmsWorker.STAGING_DIRECTORY)
        ids.filter { it.matches(Regex("[a-f0-9]{32}")) }.forEach { id ->
            File(directory, "$id.smsx").delete()
        }
    }

    private fun clearStagedSms() = synchronized(SmsStagingStorageLock.lock) {
        val directory = File(noBackupFilesDir, WeeklySmsWorker.STAGING_DIRECTORY)
        directory.listFiles()?.filter {
            it.isFile && (it.name.endsWith(".smsx") || it.name.endsWith(".tmp"))
        }?.forEach { it.delete() }
    }

    private fun registerSmsStagingChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/smsStaging")
            .setMethodCallHandler { call, result ->
                try {
                    if (!smsStagingAccessAllowed()) {
                        result.error("locked", "Unlock the app before opening staged SMS.", null)
                        return@setMethodCallHandler
                    }
                    when (call.method) {
                        "read" -> result.success(readStagedSms())
                        "complete" -> {
                            @Suppress("UNCHECKED_CAST")
                            val ids = (call.arguments as? List<String>) ?: emptyList()
                            completeStagedSms(ids)
                            result.success(null)
                        }
                        "clear" -> {
                            clearStagedSms()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    // Do not expose message contents, key material or crypto errors to logs/UI.
                    result.error("staging_unavailable",
                        "Encrypted SMS staging could not be opened. The staged data was retained.", null)
                }
            }
    }

    private fun smsStagingAccessAllowed(): Boolean =
        SmsStagingAccessPolicy.canAccess(
            appLockEnabled = settings().getBoolean("appLock", false),
            sessionUnlocked = smsStagingSessionUnlocked,
            deviceSecure = keyguard().isDeviceSecure,
            deviceLocked = keyguard().isDeviceLocked,
        )

    override fun onPause() {
        smsStagingPausedAt = android.os.SystemClock.elapsedRealtime()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        val pausedAt = smsStagingPausedAt
        smsStagingPausedAt = 0L
        if (SmsStagingAccessPolicy.shouldExpireSession(
                settings().getBoolean("appLock", false),
                pausedAt,
                android.os.SystemClock.elapsedRealtime(),
            )) {
            smsStagingSessionUnlocked = false
        }
    }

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

    private fun keyguard() = getSystemService(KEYGUARD_SERVICE) as KeyguardManager

    /** Asks for the phone's own PIN, pattern, password or fingerprint. */
    @Suppress("DEPRECATION")
    private fun unlock(result: MethodChannel.Result) {
        // With no screen lock on the phone there is no way to prove who this is.
        if (!keyguard().isDeviceSecure) {
            result.success(false)
            return
        }
        val intent = keyguard().createConfirmDeviceCredentialIntent("My Finance", "Unlock to continue")
        if (intent == null) {
            result.success(false)
            return
        }
        if (unlocking != null) {
            result.success(false)
            return
        }
        unlocking = result
        startActivityForResult(intent, unlockCode)
    }

    /** With the lock on, the recent apps list shows no picture of the records. */
    private fun hideInRecents() {
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(!settings().getBoolean("appLock", false))
        }
    }

    /** Copies text that Android should not show in previews. */
    private fun copyPrivately(text: String) {
        val clip = ClipData.newPlainText("My Finance", text)
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", true)
        }
        (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(clip)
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

    private fun notificationsOn() =
        (getSystemService(NOTIFICATION_SERVICE) as android.app.NotificationManager)
            .areNotificationsEnabled()

    private fun allowNotifications(result: MethodChannel.Result) {
        if (notificationsOn() || notifying != null) {
            result.success(notificationsOn())
            return
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            notifying = result
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), notifyCode)
        } else {
            result.success(false)
        }
    }

    /**
     * Makes the waiting reminders match the unpaid bills. A reminder that is
     * already waiting is left alone, so one the phone delayed is not lost.
     */
    private fun syncReminders(wanted: List<Map<String, Any>>) {
        val manager = WorkManager.getInstance(applicationContext)
        val old = settings().getStringSet("reminders", emptySet()) ?: emptySet()
        val keys = wanted.map { it["key"] as String }.toSet()
        for (key in old - keys) manager.cancelUniqueWork(key)
        val now = System.currentTimeMillis()
        for (item in wanted) {
            val delay = (item["millis"] as Number).toLong() - now
            if (delay > 0) {
                schedule(item["key"] as String, item["title"] as String, item["body"] as String, delay)
            }
        }
        settings().edit().putStringSet("reminders", keys).apply()
    }

    private fun schedule(key: String, title: String, body: String, delay: Long) {
        val work = OneTimeWorkRequestBuilder<DueReminderWorker>()
            .setInitialDelay(delay, TimeUnit.MILLISECONDS)
            .setInputData(workDataOf("key" to key, "title" to title, "body" to body))
            .build()
        WorkManager.getInstance(applicationContext)
            .enqueueUniqueWork(key, ExistingWorkPolicy.KEEP, work)
    }

    /** The chooser includes Google Drive, so the app itself needs no internet. */
    private fun saveFile(
        name: String,
        text: String,
        result: MethodChannel.Result,
        type: String = "application/json",
    ) {
        if (saving != null) {
            result.error("busy", "Already saving", null)
            return
        }
        saving = result
        savingText = text
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(type)
            .putExtra(Intent.EXTRA_TITLE, name)
        try {
            startActivityForResult(intent, saveCode)
        } catch (e: ActivityNotFoundException) {
            saving = null
            result.error("failed", "No file chooser on this phone", null)
        }
    }

    private fun openFile(result: MethodChannel.Result) {
        if (opening != null) {
            result.error("busy", "Already choosing a file", null)
            return
        }
        opening = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
        try {
            startActivityForResult(intent, openCode)
        } catch (e: ActivityNotFoundException) {
            opening = null
            result.error("failed", "No file chooser on this phone", null)
        }
    }

    private fun writeBackup(uri: Uri?) {
        val result = saving ?: return
        val text = savingText
        val bills = savingBills
        val billDir = savingBillDir
        saving = null
        savingText = ""
        savingBills = null
        if (uri == null) {
            result.success(if (bills == null) false else null)
            return
        }
        Thread {
            try {
                val stream = contentResolver.openOutputStream(uri, "wt")
                    ?: throw IllegalStateException("The file could not be written")
                val photos = stream.use {
                    if (bills == null) {
                        it.write(text.toByteArray())
                        0
                    } else {
                        BackupZip.write(it, text, File(billDir), bills)
                    }
                }
                settings().edit().putLong("lastBackup", System.currentTimeMillis()).apply()
                runOnUiThread { result.success(if (bills == null) true else photos) }
            } catch (e: Exception) {
                runOnUiThread { result.error("failed", e.message, null) }
            }
        }.start()
    }

    private fun readBackup(uri: Uri?) {
        val result = opening ?: return
        val bundle = openingBundle
        opening = null
        openingBundle = false
        if (uri == null) {
            result.success(null)
            return
        }
        Thread {
            try {
                val source = contentResolver.openInputStream(uri)
                    ?: throw IllegalStateException("The file could not be opened")
                val text = source.use { input ->
                    if (bundle) {
                        BackupZip.read(input, restoredBills())
                    } else {
                        BackupZip.bytes(input, 20L * 1024 * 1024).toString(Charsets.UTF_8)
                    }
                }
                runOnUiThread { result.success(text) }
            } catch (e: Exception) {
                runOnUiThread { result.error("failed", e.message, null) }
            }
        }.start()
    }

    /** Photos of an opened backup wait here until the user says restore. */
    private fun restoredBills() = File(cacheDir, "restore_bills")

    private fun keepBills(path: String, result: MethodChannel.Result) {
        Thread {
            try {
                val target = File(path).canonicalFile
                check(target.path.startsWith(File(applicationInfo.dataDir).canonicalPath)) {
                    "Not the app's own folder"
                }
                var kept = 0
                restoredBills().listFiles()?.forEach {
                    val to = File(target, it.name)
                    if (!to.exists()) {
                        it.copyTo(to)
                        kept++
                    }
                }
                restoredBills().deleteRecursively()
                runOnUiThread { result.success(kept) }
            } catch (e: Exception) {
                runOnUiThread { result.error("failed", e.message, null) }
            }
        }.start()
    }

    override fun onActivityResult(code: Int, resultCode: Int, data: Intent?) {
        if (code == saveCode || code == openCode) {
            val uri = if (resultCode == RESULT_OK) data?.data else null
            if (code == saveCode) writeBackup(uri) else readBackup(uri)
            return
        }
        if (code == unlockCode) {
            val authenticated = resultCode == RESULT_OK
            if (authenticated) smsStagingSessionUnlocked = true
            unlocking?.success(authenticated)
            unlocking = null
            return
        }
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
            // A statement is small. A huge file would exhaust the phone's memory.
            source.use { input ->
                picked().outputStream().use { output ->
                    val buffer = ByteArray(65536)
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        check(total <= 15L * 1024 * 1024) { "The file is larger than 15 MB" }
                        output.write(buffer, 0, count)
                    }
                }
            }
            result.success(true)
        } catch (e: Exception) {
            result.error("failed", e.message, null)
        }
    }

    /** Reading a PDF is slow, so it runs away from the screen's thread. */
    private fun text(password: String, remember: Boolean, result: MethodChannel.Result) {
        Thread {
            try {
                val saved = StatementPasswords(applicationContext)
                val text = try {
                    extract(password)
                } catch (e: InvalidPasswordException) {
                    // Nothing typed yet: try the ones the user asked to keep.
                    if (password.isNotEmpty()) throw e
                    saved.all().firstNotNullOfOrNull {
                        try {
                            extract(it)
                        } catch (wrong: InvalidPasswordException) {
                            null
                        }
                    } ?: throw e
                }
                // Only a password that opened the file is worth keeping. If it
                // cannot be kept, the statement is still read.
                if (remember) {
                    try {
                        saved.add(password)
                    } catch (e: Exception) {
                    }
                }
                runOnUiThread { result.success(text) }
            } catch (e: InvalidPasswordException) {
                runOnUiThread { result.error("password", "Password needed", null) }
            } catch (e: Throwable) {
                runOnUiThread { result.error("failed", e.message, null) }
            }
        }.start()
    }

    private fun extract(password: String): String =
        PDDocument.load(picked(), password).use { document ->
            PDFTextStripper().apply { sortByPosition = true }.getText(document)
        }

    override fun onRequestPermissionsResult(
        code: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(code, permissions, grantResults)
        if (code == notifyCode) {
            notifying?.success(notificationsOn())
            notifying = null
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
