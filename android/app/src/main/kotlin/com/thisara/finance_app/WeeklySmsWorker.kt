package com.thisara.finance_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.provider.Telephony
import androidx.core.content.ContextCompat
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/** Weekly, idempotent SMS capture. It never creates ledger transactions. */
class WeeklySmsWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        // WorkManager can retain an already-enqueued one-time request after the
        // user disables capture. Re-check the preference at execution time.
        if (!applicationContext.getSharedPreferences("finance", Context.MODE_PRIVATE)
                .getBoolean("weeklyScan", false)) return Result.success()
        if (ContextCompat.checkSelfPermission(applicationContext, Manifest.permission.READ_SMS)
            != PackageManager.PERMISSION_GRANTED) return Result.success()
        val now = System.currentTimeMillis()
        val since = now - TimeUnit.DAYS.toMillis(10)
        val directory = File(applicationContext.noBackupFilesDir, STAGING_DIRECTORY)
        try {
            if (!directory.exists() && !directory.mkdirs()) return Result.retry()
            // Incomplete temporary writes are never treated as staged messages.
            // A second WorkManager request may be active; only remove stale temp files.
            directory.listFiles()?.filter {
                it.name.endsWith(".tmp") && now - it.lastModified() > TimeUnit.HOURS.toMillis(1)
            }?.forEach { it.delete() }
            val publicKey = SmsStagingCrypto.publicKey(applicationContext)
            val cursor = applicationContext.contentResolver.query(
                Telephony.Sms.Inbox.CONTENT_URI,
                arrayOf(Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
                "${Telephony.Sms.DATE} >= ? AND ${Telephony.Sms.DATE} <= ?",
                arrayOf(since.toString(), now.toString()),
                "${Telephony.Sms.DATE} DESC",
            ) ?: return Result.retry()
            cursor.use {
                val senderIndex = cursor.getColumnIndex(Telephony.Sms.ADDRESS)
                val bodyIndex = cursor.getColumnIndex(Telephony.Sms.BODY)
                val dateIndex = cursor.getColumnIndex(Telephony.Sms.DATE)
                if (senderIndex < 0 || bodyIndex < 0 || dateIndex < 0) return Result.retry()
                while (cursor.moveToNext()) {
                    val sender = cursor.getString(senderIndex)?.trim().orEmpty()
                    val body = cursor.getString(bodyIndex).orEmpty()
                    // Stop promptly if the user opts out while this scan is running.
                    if (!applicationContext.getSharedPreferences("finance", Context.MODE_PRIVATE)
                            .getBoolean("weeklyScan", false)) return Result.success()
                    val receivedAt = cursor.getLong(dateIndex)
                    if (sender.isEmpty() || body.isEmpty() || receivedAt < since ||
                        receivedAt > now || SmsSecurityFilter.isSensitive(body) || !mentionsMoney(body)) continue
                    val masked = maskSensitiveText(body)
                    val id = stableId("$sender|$receivedAt|$masked")
                    val target = File(directory, "$id.smsx")
                    if (target.exists()) continue
                    val payload = JSONObject()
                        .put("version", 1)
                        .put("id", id)
                        .put("sender", sender)
                        .put("body", masked)
                        .put("receivedAt", receivedAt)
                        .toString()
                        .toByteArray(Charsets.UTF_8)
                    val encrypted = SmsStagingCrypto.encrypt(payload, publicKey)
                    val temporary = File.createTempFile("$id-", ".tmp", directory)
                    FileOutputStream(temporary).use { stream ->
                        stream.write(encrypted)
                        stream.fd.sync()
                    }
                    synchronized(SmsStagingStorageLock.lock) {
                        // Serialize the final opt-in check with foreground clear operations.
                        if (!applicationContext.getSharedPreferences("finance", Context.MODE_PRIVATE)
                                .getBoolean("weeklyScan", false)) {
                            temporary.delete()
                            return Result.success()
                        }
                        if (!temporary.renameTo(target)) {
                            temporary.delete()
                            if (!target.exists()) return Result.retry()
                        }
                    }
                }
            }
        } catch (_: SecurityException) {
            return Result.success()
        } catch (_: Exception) {
            return Result.retry()
        }
        applicationContext.getSharedPreferences("finance", Context.MODE_PRIVATE)
            .edit().putLong("weeklyLastRun", now).apply()
        return Result.success()
    }

    private fun mentionsMoney(body: String): Boolean =
        Regex("\\b(?:LKR|Rs\\.?)\\s*\\d", RegexOption.IGNORE_CASE).containsMatchIn(body)

    /** Keep only the amount and a short masked sample; hide links and long identifiers. */
    private fun maskSensitiveText(input: String): String {
        var text = Regex("https?://\\S+", RegexOption.IGNORE_CASE).replace(input, "[link]")
        val amounts = Regex("\\b(?:LKR|Rs\\.?)\\s*[\\d,]+(?:\\.\\d{1,2})?",
            RegexOption.IGNORE_CASE)
        val saved = mutableListOf<String>()
        text = amounts.replace(text) {
            saved.add(it.value)
            "§AMOUNT${saved.lastIndex}§"
        }
        text = Regex("(?<![A-Za-z])\\d{4,}(?![A-Za-z])").replace(text, "[number]")
        saved.forEachIndexed { index, amount -> text = text.replace("§AMOUNT${index}§", amount) }
        return text.take(1000)
    }

    private fun stableId(value: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))
        return digest.take(16).joinToString("") { "%02x".format(it) }
    }

    companion object {
        const val STAGING_DIRECTORY = "sms-staging"
    }
}
