package com.thisara.finance_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import net.zetetic.database.sqlcipher.SQLiteDatabase
import android.provider.Telephony
import androidx.core.content.ContextCompat
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.TimeUnit

/** Weekly, idempotent SMS capture. It never creates ledger transactions. */
class WeeklySmsWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        if (ContextCompat.checkSelfPermission(applicationContext, Manifest.permission.READ_SMS)
            != PackageManager.PERMISSION_GRANTED) return Result.success()
        val now = System.currentTimeMillis()
        val since = now - TimeUnit.DAYS.toMillis(10)
        val databaseKey = try { DeviceDbKeyStore.load(applicationContext) } catch (_: Exception) { null }
            ?: return Result.retry()
        System.loadLibrary("sqlcipher")
        val databaseFile = applicationContext.getDatabasePath("finance.db")
        if (!databaseFile.exists()) return Result.retry()
        val db = try {
            // sqlcipher-android 4.x uses the five-argument openOrCreateDatabase
            // API. The file-existence check above prevents accidental creation
            // when the app's encrypted database has not been initialized.
            SQLiteDatabase.openOrCreateDatabase(
                databaseFile,
                databaseKey,
                null,
                null,
                null,
            )
        } catch (_: Exception) {
            return Result.retry()
        }

        try {
            // The native worker must obey the same personal-only gate as Store.
            // It fails closed rather than creating a legacy/unscoped SMS table.
            val personal = db.rawQuery(
                "SELECT workspace_id FROM workspaces WHERE workspace_type='personal' AND status='active'",
                emptyArray(),
            )
            val workspaceId = personal.use {
                if (it.count != 1 || !it.moveToFirst()) return Result.failure()
                it.getString(0)?.takeIf { value -> value.isNotBlank() } ?: return Result.failure()
            }
            val otherWorkspaces = db.rawQuery(
                "SELECT COUNT(*) FROM workspaces WHERE workspace_type!='personal' OR status!='active'",
                emptyArray(),
            )
            val hasOtherWorkspace = otherWorkspaces.use { it.moveToFirst() && it.getInt(0) != 0 }
            if (hasOtherWorkspace) return Result.failure()

            val owner = db.rawQuery(
                "SELECT COUNT(*) FROM workspace_members WHERE workspace_id=? AND member_id='local-owner' AND role='OWNER' AND status='active'",
                arrayOf(workspaceId),
            )
            if (owner.use { !it.moveToFirst() || it.getInt(0) != 1 }) return Result.failure()

            val device = db.rawQuery(
                "SELECT device_id FROM workspace_devices WHERE workspace_id=? AND member_id='local-owner' AND revoked_at IS NULL",
                arrayOf(workspaceId),
            )
            val deviceId = device.use {
                if (it.count != 1 || !it.moveToFirst()) return Result.failure()
                it.getString(0)?.takeIf { value -> value.isNotBlank() } ?: return Result.failure()
            }

            val columns = mutableSetOf<String>()
            db.rawQuery("PRAGMA table_info(sms_pending)", emptyArray()).use { cursor ->
                val nameIndex = cursor.getColumnIndex("name")
                while (cursor.moveToNext()) columns.add(cursor.getString(nameIndex))
            }
            val required = setOf(
                "id", "sender", "body", "received_at", "processed", "workspace_id",
                "record_id", "device_id", "updated_at", "lamport_clock", "is_deleted", "created_by",
            )
            if (!columns.containsAll(required)) return Result.failure()

            val foreignRows = db.rawQuery(
                "SELECT COUNT(*) FROM sms_pending WHERE workspace_id IS NULL OR workspace_id != ?",
                arrayOf(workspaceId),
            )
            if (foreignRows.use { !it.moveToFirst() || it.getInt(0) != 0 }) return Result.failure()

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
                    val sender = cursor.getString(senderIndex) ?: continue
                    val body = cursor.getString(bodyIndex) ?: continue
                    val receivedAt = cursor.getLong(dateIndex)
                    if (receivedAt < since || receivedAt > now || isSecurityMessage(body)) continue
                    val masked = maskSensitiveText(body)
                    val id = stableId("$sender|$receivedAt|$masked")
                    db.execSQL(
                        """INSERT OR IGNORE INTO sms_pending(
                            id,sender,body,received_at,processed,workspace_id,record_id,
                            device_id,updated_at,lamport_clock,is_deleted,created_by
                        ) VALUES(?,?,?,?,0,?,?,?,?,0,0,'local-owner')""",
                        arrayOf<Any>(
                            id, sender, masked, receivedAt, workspaceId,
                            UUID.randomUUID().toString(), deviceId, receivedAt,
                        ),
                    )
                }
            }
        } catch (_: SecurityException) {
            return Result.success()
        } catch (_: Exception) {
            return Result.retry()
        } finally {
            db.close()
        }
        return Result.success()
    }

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
