package com.thisara.finance_app.phase2

import android.content.Context
import net.zetetic.database.sqlcipher.SQLiteDatabase
import java.io.File
import java.security.SecureRandom

/**
 * Disposable SQLCipher test database. Never points at finance.db.
 * The random passphrase is returned to the caller and must be wrapped by
 * Phase2KeyManager before any persistent integration is considered.
 */
object Phase2SqlCipherPoc {
    init {
        System.loadLibrary("sqlcipher")
    }

    data class Opened(val database: SQLiteDatabase, val databaseFile: File, val dek: ByteArray)

    fun createDisposableDatabase(context: Context): Opened {
        val directory = File(context.cacheDir, "phase2-sqlcipher-poc").apply {
            deleteRecursively()
            mkdirs()
        }
        val file = File(directory, "synthetic-encrypted.db")
        val dek = ByteArray(32).also(SecureRandom()::nextBytes)
        val database = SQLiteDatabase.openOrCreateDatabase(file, dek, null, null, null)
        database.execSQL("CREATE TABLE poc_records (id INTEGER PRIMARY KEY, marker TEXT NOT NULL)")
        database.execSQL("INSERT INTO poc_records(marker) VALUES (?)", arrayOf("SYNTHETIC_PHASE2_ONLY"))
        return Opened(database, file, dek)
    }

    fun openExisting(file: File, dek: ByteArray): SQLiteDatabase =
        SQLiteDatabase.openOrCreateDatabase(file, dek, null, null, null)

    fun cleanup(context: Context) {
        File(context.cacheDir, "phase2-sqlcipher-poc").deleteRecursively()
    }
}
