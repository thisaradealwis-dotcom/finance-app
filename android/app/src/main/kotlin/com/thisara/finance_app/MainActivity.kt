package com.thisara.finance_app

import android.Manifest
import android.content.ActivityNotFoundException
import android.app.KeyguardManager
import android.content.ClipData
import android.content.ClipboardManager
import android.os.Build
import android.os.StatFs
import android.os.PersistableBundle
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.CalendarContract
import android.provider.Telephony
import android.view.WindowManager
import androidx.work.ExistingWorkPolicy
import androidx.core.content.FileProvider
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.workDataOf
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterActivity
import java.util.concurrent.TimeUnit
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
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
    private val saveCode = 4104
    private val openCode = 4105
    private val notifyCode = 4106
    private var notifying: MethodChannel.Result? = null
    private var saving: MethodChannel.Result? = null
    private var savingText = ""
    private var opening: MethodChannel.Result? = null
    private var pendingSharedEmail: String? = null
    private var shareChannel: MethodChannel? = null
    private val databaseKeyCode = 4107
    private val advisorModelPickCode = 4108
    private var advisorModelPickResult: MethodChannel.Result? = null
    private var advisorAiBridge: AdvisorAiBridge? = null
    private var databaseKeyResult: MethodChannel.Result? = null
    private var pendingDatabaseKeyManager: DatabaseKeyManager? = null
    private var pendingDatabaseExists = false
    private var lastDeviceAuthenticationAt = 0L
    // Statement PDFs are kept only in memory; never write plaintext statements to cache.
    private var pickedStatementBytes: ByteArray? = null

    override fun onDestroy() {
        forgetPickedStatement()
        advisorAiBridge?.close()
        advisorAiBridge = null
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        captureSharedEmail(intent)
        super.onCreate(savedInstanceState)
        // Retire legacy periodic/manual SMS jobs after upgrade. The worker is inert as a second safety layer.
        disableBackgroundSmsScan()
        // Protect financial screens from screenshots, screen recordings and task previews.
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
    }

    override fun onResume() {
        super.onResume()
        hideInRecents()
        deliverPendingSharedEmail()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureSharedEmail(intent)
        deliverPendingSharedEmail()
    }


    private fun deliverPendingSharedEmail() {
        val shared = pendingSharedEmail ?: return
        shareChannel?.invokeMethod("sharedEmail", shared)
    }

    private fun captureSharedEmail(source: Intent?) {
        if (source?.action != Intent.ACTION_SEND) return
        val mime = source.type?.lowercase() ?: return
        if (mime != "text/plain" && mime != "text/html") return
        val shared = source.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            ?: source.getCharSequenceExtra(Intent.EXTRA_HTML_TEXT)?.toString()
            ?: return
        if (shared.isBlank() || shared.length > 100_000) return
        val text = if (mime == "text/html") {
            android.text.Html.fromHtml(shared, android.text.Html.FROM_HTML_MODE_COMPACT).toString()
        } else shared
        if (text.isBlank() || text.length > 100_000) return
        pendingSharedEmail = text
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PDFBoxResourceLoader.init(applicationContext)
        advisorAiBridge = AdvisorAiBridge(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/advisor_ai")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickLiteRtModel" -> pickLiteRtModel(result)
                    "geminiStatus", "geminiDownload", "geminiGenerate",
                    "liteRtStatus", "liteRtGenerate" -> {
                        val bridge = advisorAiBridge
                        if (bridge == null) {
                            result.error("unavailable", "On-device AI is unavailable.", null)
                        } else {
                            bridge.execute(call.method, call.arguments) { outcome ->
                                runOnUiThread {
                                    outcome.fold(
                                        onSuccess = { result.success(it) },
                                        onFailure = { error ->
                                            result.error(
                                                "advisor_ai_failed",
                                                error.message ?: "The on-device model could not complete the request.",
                                                null,
                                            )
                                        },
                                    )
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/share")
        shareChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeInitial" -> {
                    val value = pendingSharedEmail
                    pendingSharedEmail = null
                    result.success(value)
                }
                "acknowledge" -> {
                    pendingSharedEmail = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        deliverPendingSharedEmail()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/lock")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "state" -> result.success(
                        mapOf("secure" to keyguard().isDeviceSecure,
                              "on" to settings().getBoolean("appLock", false)),
                    )
                    "set" -> {
                        // Written at once: a closed app must not forget that it is locked.
                        settings().edit().putBoolean("appLock", call.arguments == true).commit()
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "availableBytes" -> {
                        try {
                            // filesDir is guaranteed to exist even on a fresh install.
                            result.success(StatFs(filesDir.absolutePath).availableBytes)
                        } catch (_: Exception) {
                            result.error(
                                "storage_unavailable",
                                "Available device storage could not be verified.",
                                null
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/database")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openKey" -> requestDatabaseKey(result)
                    "migrationPending" -> {
                        try {
                            result.success(DatabaseKeyManager(applicationContext).isMigrationPending())
                        } catch (_: Exception) {
                            result.error(
                                "database_key_unavailable",
                                "Secure database migration state is unavailable.",
                                null,
                            )
                        }
                    }
                    "markInitialized" -> {
                        try {
                            DatabaseKeyManager(applicationContext).markInitialized()
                            result.success(null)
                        } catch (_: Exception) {
                            result.error(
                                "database_key_unavailable",
                                "Secure database setup could not be completed.",
                                null,
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> saveFile(
                        call.argument<String>("name") ?: "finance-backup.json",
                        call.argument<String>("text") ?: "",
                        result,
                    )
                    "open" -> openFile(result)
                    "share" -> shareEncryptedFile(
                        call.argument<String>("text") ?: "",
                        result,
                    )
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
                        forgetPickedStatement()
                        result.success(null)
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
                } catch (_: ActivityNotFoundException) {
                    result.error("no_calendar", "No calendar app is available.", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/sms")
            .setMethodCallHandler { call, result ->
                if (call.method == "weekly") {
                    // Background SMS scanning is disabled until encrypted staging is approved and implemented.
                    result.success(false)
                } else if (call.method == "weeklyLastRun") {
                    result.success(0L)
                } else if (call.method == "setWeekly" || call.method == "runBackgroundNow") {
                    // Keep the channel contract stable, but never enqueue a worker that can persist SMS.
                    disableBackgroundSmsScan()
                    result.success(false)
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

    /** Cancels every legacy background SMS job; foreground, user-initiated reads remain available. */
    private fun disableBackgroundSmsScan() {
        settings().edit().putBoolean("weeklyScan", false).apply()
        val manager = WorkManager.getInstance(applicationContext)
        manager.cancelUniqueWork("finance-weekly-sms-scan")
        manager.cancelUniqueWork("finance-weekly-sms-manual-test")
    }


    /**
     * Requests device credential authentication before unwrapping the SQLCipher
     * key. Existing plaintext databases are rejected for a separate migration.
     */
    @Suppress("DEPRECATION")
    private fun requestDatabaseKey(result: MethodChannel.Result) {
        if (databaseKeyResult != null) {
            result.error("busy", "Database authentication is already in progress.", null)
            return
        }
        if (!keyguard().isDeviceSecure) {
            result.error(
                "device_credential_required",
                "Set a secure device PIN, pattern or password before using financial records.",
                null,
            )
            return
        }
        // Reuse the immediately preceding successful app-unlock prompt.
        // Android Keystore enforces its own authentication validity window.
        if (System.currentTimeMillis() - lastDeviceAuthenticationAt < 25_000L) {
            releaseDatabaseKey(result, getDatabasePath("finance.db").exists())
            return
        }
        val intent = keyguard().createConfirmDeviceCredentialIntent(
            "Protect your financial records",
            "Authenticate to unlock your encrypted database",
        )
        if (intent == null) {
            result.error(
                "device_authentication_unavailable",
                "Device authentication is unavailable. The database remains locked.",
                null,
            )
            return
        }
        databaseKeyResult = result
        pendingDatabaseKeyManager = DatabaseKeyManager(applicationContext)
        pendingDatabaseExists = getDatabasePath("finance.db").exists()
        try {
            startActivityForResult(intent, databaseKeyCode)
        } catch (_: Exception) {
            databaseKeyResult = null
            pendingDatabaseKeyManager = null
            result.error(
                "device_authentication_unavailable",
                "Device authentication could not be started. The database remains locked.",
                null,
            )
        }
    }

    private fun releaseDatabaseKey(
        result: MethodChannel.Result,
        databaseExists: Boolean,
        manager: DatabaseKeyManager = DatabaseKeyManager(applicationContext),
    ) {
        try {
            val key = manager.openKey(databaseExists)
            // Count database-key authentication only after Keystore successfully unwraps the key.
            lastDeviceAuthenticationAt = System.currentTimeMillis()
            result.success(key)
        } catch (error: DatabaseKeyException) {
            result.error(
                error.errorCode,
                "The encrypted database could not be unlocked. No replacement key was created.",
                null,
            )
        } catch (_: Exception) {
            result.error(
                "database_key_unavailable",
                "The encrypted database could not be unlocked. No replacement key was created.",
                null,
            )
        }
    }

    private fun keyguard() = getSystemService(KEYGUARD_SERVICE) as KeyguardManager

    /** Asks for the phone's own PIN, pattern, or password. */
    @Suppress("DEPRECATION")
    private fun unlock(result: MethodChannel.Result) {
        // App lock enabled without a secure device credential must fail closed.
        if (!keyguard().isDeviceSecure) {
            result.success(false)
            return
        }
        val intent = keyguard().createConfirmDeviceCredentialIntent(
            "My Finance",
            "Unlock to continue",
        )
        if (intent == null) {
            // An unavailable credential prompt is not proof of identity.
            result.success(false)
            return
        }
        if (unlocking != null) {
            result.success(false)
            return
        }
        unlocking = result
        try {
            startActivityForResult(intent, unlockCode)
        } catch (_: Exception) {
            unlocking = null
            result.success(false)
        }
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

    /** Wipes the in-memory statement after import or when the activity closes. */
    private fun forgetPickedStatement() {
        pickedStatementBytes?.fill(0)
        pickedStatementBytes = null
    }

    /** Android's own file chooser, so no storage permission is needed. */
    private fun pick(result: MethodChannel.Result) {
        if (picking != null) {
            result.error("busy", "Already choosing a file", null)
            return
        }
        forgetPickedStatement()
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
    private fun saveFile(name: String, text: String, result: MethodChannel.Result) {
        if (saving != null) {
            result.error("busy", "Already saving", null)
            return
        }
        saving = result
        savingText = text
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/json")
            .putExtra(Intent.EXTRA_TITLE, name)
        try {
            startActivityForResult(intent, saveCode)
        } catch (e: ActivityNotFoundException) {
            saving = null
            result.error("failed", "No file chooser on this phone", null)
        }
    }

    /**
     * Shares only the already-encrypted backup bundle through Android's Sharesheet.
     * The temporary file lives in app-private cache and is exposed read-only
     * to the selected target through a short-lived content URI grant.
     */
    private fun shareEncryptedFile(text: String, result: MethodChannel.Result) {
        if (text.isBlank() || text.toByteArray(Charsets.UTF_8).size > 16 * 1024 * 1024) {
            result.error("invalid_transfer", "The encrypted transfer is empty or too large.", null)
            return
        }
        try {
            val directory = File(cacheDir, "shared")
            if (!directory.exists() && !directory.mkdirs()) {
                throw IllegalStateException("Private sharing folder unavailable")
            }
            val target = File(directory, "finance-family-transfer.json")
            val temporary = File(directory, "finance-family-transfer.json.tmp")
            temporary.writeText(text, Charsets.UTF_8)
            if (!temporary.renameTo(target)) {
                temporary.delete()
                throw IllegalStateException("Could not prepare encrypted transfer")
            }
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                target,
            )
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "application/json"
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newUri(contentResolver, "Encrypted Finance backup", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, "Share encrypted family transfer"))
                .also { result.success(true) }
        } catch (_: ActivityNotFoundException) {
            result.error("share_unavailable", "No sharing app is available on this phone.", null)
        } catch (_: Exception) {
            result.error("share_failed", "Could not prepare the encrypted transfer for sharing.", null)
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
        saving = null
        savingText = ""
        if (uri == null) {
            result.success(false)
            return
        }
        Thread {
            try {
                val stream = contentResolver.openOutputStream(uri, "wt")
                    ?: throw IllegalStateException("The file could not be written")
                stream.use { it.write(text.toByteArray()) }
                settings().edit().putLong("lastBackup", System.currentTimeMillis()).apply()
                runOnUiThread { result.success(true) }
            } catch (_: Exception) {
                runOnUiThread { result.error("failed", "The selected file could not be saved.", null) }
            }
        }.start()
    }

    private fun readBackup(uri: Uri?) {
        val result = opening ?: return
        opening = null
        if (uri == null) {
            result.success(null)
            return
        }
        Thread {
            try {
                val source = contentResolver.openInputStream(uri)
                    ?: throw IllegalStateException("The file could not be opened")
                val bytes = java.io.ByteArrayOutputStream()
                source.use { input ->
                    val buffer = ByteArray(65536)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        check(bytes.size() + count <= 20 * 1024 * 1024) { "The file is too large" }
                        bytes.write(buffer, 0, count)
                    }
                }
                val text = bytes.toString("UTF-8")
                runOnUiThread { result.success(text) }
            } catch (_: Exception) {
                runOnUiThread { result.error("failed", "The selected file could not be read.", null) }
            }
        }.start()
    }

    private fun pickLiteRtModel(result: MethodChannel.Result) {
        if (advisorModelPickResult != null) {
            result.error("busy", "A model file selection is already open.", null)
            return
        }
        advisorModelPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        try {
            startActivityForResult(intent, advisorModelPickCode)
        } catch (_: ActivityNotFoundException) {
            advisorModelPickResult = null
            result.error("picker_unavailable", "No file picker is available on this device.", null)
        }
    }

    private fun importLiteRtModel(uri: Uri, result: MethodChannel.Result) {
        Thread {
            val directory = File(filesDir, "advisor_models")
            val temporary = File(directory, "selected.litertlm.tmp")
            val destination = File(directory, "selected.litertlm")
            val previous = File(directory, "selected.litertlm.previous")
            try {
                directory.mkdirs()
                val name = contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
                    ?: ""
                require(name.lowercase().endsWith(".litertlm")) {
                    "Select a .litertlm model file."
                }
                val input = contentResolver.openInputStream(uri)
                    ?: throw IllegalStateException("The selected model file could not be opened.")
                var total = 0L
                val buffer = ByteArray(64 * 1024)
                try {
                    input.use { source ->
                        temporary.outputStream().buffered().use { output ->
                            while (true) {
                                val count = source.read(buffer)
                                if (count < 0) break
                                total += count
                                require(total <= 2L * 1024 * 1024 * 1024) {
                                    "The model file exceeds the 2 GB import limit."
                                }
                                output.write(buffer, 0, count)
                            }
                        }
                    }
                } finally {
                    buffer.fill(0)
                }
                require(total > 0L) { "The selected model file is empty." }
                previous.delete()
                if (destination.exists() && !destination.renameTo(previous)) {
                    throw IllegalStateException("The existing model could not be safely replaced.")
                }
                if (!temporary.renameTo(destination)) {
                    if (previous.exists()) previous.renameTo(destination)
                    throw IllegalStateException("The new model could not be installed.")
                }
                try {
                    // Close any engine holding the previous model before validating
                    // the replacement, even if both files have the same size.
                    advisorAiBridge?.modelImported()
                    check(advisorAiBridge?.validateImportedModel() == true) {
                        "The model could not be loaded by LiteRT-LM on this device."
                    }
                    previous.delete()
                } catch (error: Exception) {
                    destination.delete()
                    if (previous.exists()) previous.renameTo(destination)
                    advisorAiBridge?.modelImported()
                    throw IllegalArgumentException(
                        "The selected .litertlm file is not compatible with this device or runtime.",
                        error,
                    )
                }
                runOnUiThread { result.success(mapOf("status" to "model_ready", "modelBytes" to total)) }
            } catch (error: Exception) {
                temporary.delete()
                runOnUiThread {
                    result.error(
                        "model_import_failed",
                        error.message ?: "The model file could not be imported.",
                        null,
                    )
                }
            }
        }.start()
    }

    override fun onActivityResult(code: Int, resultCode: Int, data: Intent?) {
        if (code == advisorModelPickCode) {
            val pending = advisorModelPickResult
            advisorModelPickResult = null
            val uri = if (resultCode == RESULT_OK) data?.data else null
            if (pending != null) {
                if (uri == null) pending.success(false) else importLiteRtModel(uri, pending)
            }
            return
        }
        if (code == saveCode || code == openCode) {
            val uri = if (resultCode == RESULT_OK) data?.data else null
            if (code == saveCode) writeBackup(uri) else readBackup(uri)
            return
        }
        if (code == unlockCode) {
            val authenticated = resultCode == RESULT_OK
            if (authenticated) lastDeviceAuthenticationAt = System.currentTimeMillis()
            unlocking?.success(authenticated)
            unlocking = null
            return
        }
        if (code == databaseKeyCode) {
            val pending = databaseKeyResult
            val manager = pendingDatabaseKeyManager
            databaseKeyResult = null
            pendingDatabaseKeyManager = null
            if (pending == null) return
            if (resultCode != RESULT_OK || manager == null) {
                pending.error(
                    "authentication_cancelled",
                    "Authentication was cancelled. The database remains locked.",
                    null,
                )
                return
            }
            releaseDatabaseKey(pending, pendingDatabaseExists, manager)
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
        var output: WipingByteArrayOutputStream? = null
        try {
            val source = contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("The file could not be opened")
            // Keep statement bytes in memory only. A plaintext PDF in cache could
            // survive a crash or be exposed by a later file-system inspection.
            val bufferOutput = WipingByteArrayOutputStream()
            output = bufferOutput
            val buffer = ByteArray(65536)
            try {
                source.use { input ->
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        check(total <= 15L * 1024 * 1024) { "The file is larger than 15 MB" }
                        bufferOutput.write(buffer, 0, count)
                    }
                }
            } finally {
                buffer.fill(0)
            }
            pickedStatementBytes = bufferOutput.takeAndWipe()
            output = null
            result.success(true)
        } catch (e: Exception) {
            output?.wipe()
            forgetPickedStatement()
            result.error("failed", "The selected statement could not be read.", null)
        }
    }

    /** Reading a PDF is slow, so it runs away from the screen's thread. */
    private fun text(password: String, remember: Boolean, result: MethodChannel.Result) {
        Thread {
            try {
                val statement = pickedStatementBytes
                    ?: throw IllegalStateException("No statement is selected")
                val saved = StatementPasswords(applicationContext)
                val text = try {
                    extract(statement, password)
                } catch (error: InvalidPasswordException) {
                    // Only try remembered values when the user has not typed one.
                    if (password.isNotEmpty()) throw error
                    saved.all().firstNotNullOfOrNull { previous ->
                        try {
                            extract(statement, previous)
                        } catch (_: InvalidPasswordException) {
                            null
                        }
                    } ?: throw error
                }
                // Save only a password that successfully opened the selected PDF.
                // Failure to remember it must not prevent a one-time import.
                if (remember && password.isNotEmpty()) {
                    try {
                        saved.add(password)
                    } catch (_: Exception) {
                        // Continue with the successfully read statement.
                    }
                }
                runOnUiThread { result.success(text) }
            } catch (error: InvalidPasswordException) {
                runOnUiThread { result.error("password", "Password needed", null) }
            } catch (_: Throwable) {
                runOnUiThread { result.error("failed", "The statement could not be read.", null) }
            }
        }.start()
    }

    private fun extract(statement: ByteArray, password: String): String =
        PDDocument.load(statement, password).use { document ->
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
        } catch (_: Exception) {
            result.error("failed", "SMS messages could not be read.", null)
        }
    }
}

private class WipingByteArrayOutputStream : ByteArrayOutputStream() {
    fun takeAndWipe(): ByteArray {
        val result = toByteArray()
        wipe()
        return result
    }

    fun wipe() {
        buf.fill(0)
        reset()
    }
}
