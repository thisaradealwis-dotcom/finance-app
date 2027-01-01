package com.thisara.finance_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.database.sqlite.SQLiteDatabase
import android.provider.Telephony
import androidx.core.content.ContextCompat
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/** Weekly, idempotent SMS capture. It never creates ledger transactions. */
class WeeklySmsWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val preferences = applicationContext.getSharedPreferences("finance", Context.MODE_PRIVATE)
        if (!preferences.getBoolean("smsConsentAccepted", false) ||
            !preferences.getBoolean("weeklyScan", false)) return Result.success()
        if (ContextCompat.checkSelfPermission(applicationContext, Manifest.permission.READ_SMS)
            != PackageManager.PERMISSION_GRANTED) return Result.success()
        val now = System.currentTimeMillis()
        val since = now - TimeUnit.DAYS.toMillis(10)
        // Never finance.db: it is encrypted, and Android deletes a database it
        // cannot read. The app moves these rows in when it next looks.
        val databaseFile = applicationContext.getDatabasePath("sms_queue.db")
        databaseFile.parentFile?.mkdirs()
        val db = SQLiteDatabase.openOrCreateDatabase(databaseFile.absolutePath, null)
        try {
            db.execSQL("""CREATE TABLE IF NOT EXISTS sms_pending (
                id TEXT PRIMARY KEY, sender TEXT NOT NULL, body TEXT NOT NULL,
                received_at INTEGER NOT NULL, processed INTEGER NOT NULL DEFAULT 0
            )""")
            applicationContext.contentResolver.query(
                Telephony.Sms.Inbox.CONTENT_URI,
                arrayOf(Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
                "${Telephony.Sms.DATE} >= ? AND ${Telephony.Sms.DATE} <= ?",
                arrayOf(since.toString(), now.toString()),
                "${Telephony.Sms.DATE} DESC",
            )?.use { cursor ->
                val senderIndex = cursor.getColumnIndex(Telephony.Sms.ADDRESS)
                val bodyIndex = cursor.getColumnIndex(Telephony.Sms.BODY)
                val dateIndex = cursor.getColumnIndex(Telephony.Sms.DATE)
                while (cursor.moveToNext()) {
                    if (!smsProcessingEnabled(preferences)) break
                    val sender = cursor.getString(senderIndex) ?: continue
                    val body = cursor.getString(bodyIndex) ?: continue
                    val receivedAt = cursor.getLong(dateIndex)
                    if (receivedAt < since || receivedAt > now || isSecurityMessage(body) ||
                        !mentionsMoney(body)) continue
                    val masked = maskSensitiveText(body)
                    val id = stableId("$sender|$receivedAt|$masked")
                    db.execSQL(
                        "INSERT OR IGNORE INTO sms_pending(id,sender,body,received_at,processed) VALUES(?,?,?,?,0)",
                        arrayOf<Any>(id, sender, masked, receivedAt),
                    )
                }
            }
            if (!smsProcessingEnabled(preferences)) {
                db.delete("sms_pending", null, null)
                return Result.success()
            }
        } catch (_: SecurityException) {
            return Result.success()
        } catch (_: Exception) {
            return Result.retry()
        } finally {
            db.close()
        }
        preferences.edit().putLong("weeklyLastRun", now).apply()
        return Result.success()
    }

    private fun smsProcessingEnabled(preferences: android.content.SharedPreferences) =
        preferences.getBoolean("smsConsentAccepted", false) &&
            preferences.getBoolean("weeklyScan", false)

    /** Personal messages are never copied. */
    private fun mentionsMoney(body: String): Boolean =
        Regex("\\b(?:LKR|Rs\\.?)\\s*\\d", RegexOption.IGNORE_CASE).containsMatchIn(body)

    private fun isSecurityMessage(body: String): Boolean =
        Regex(
            "\\b(otp|one[- ]time( password| code)?|verification code|authentication code|" +
                "passcode|security code|pin( code)?|transaction password|login code|" +
                "do not share|never share|do not disclose|to approve|approve this transaction|" +
                "use the code|enter the code)\\b",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(body)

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
        return text.take(2000)
    }

    private fun stableId(value: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))
        return digest.take(16).joinToString("") { "%02x".format(it) }
    }
}
