package com.thisara.finance_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The key of the records database: 32 random bytes, stored only in a form that
 * this phone's Android Keystore can open. It is not tied to the screen lock, so
 * changing or removing the PIN cannot destroy the records.
 */
internal object DatabaseKey {
    private const val ALIAS = "finance.database.wrap.v1"
    private const val FILE = "finance-database-key-v1"

    fun get(context: Context): String {
        val file = File(context.noBackupFilesDir, FILE)
        if (file.exists()) {
            val (iv, sealed) = file.readText().split(':').map { Base64.decode(it, Base64.NO_WRAP) }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val key = store().getKey(ALIAS, null) as? SecretKey
                ?: error("The phone no longer holds the database key.")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            return Base64.encodeToString(cipher.doFinal(sealed), Base64.NO_WRAP)
        }
        // A new key must never be made for a database that is already encrypted.
        val database = context.getDatabasePath("finance.db")
        check(!database.exists() || database.length() == 0L || isPlain(database)) {
            "The database key file is missing. No new key was made."
        }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, generator.generateKey())
        val bytes = ByteArray(32).also(SecureRandom()::nextBytes)
        val text = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(cipher.doFinal(bytes), Base64.NO_WRAP)
        val temporary = File(context.noBackupFilesDir, "$FILE.tmp")
        FileOutputStream(temporary).use {
            it.write(text.toByteArray(Charsets.UTF_8))
            it.fd.sync()
        }
        check(temporary.renameTo(file)) { "Could not save the database key." }
        return Base64.encodeToString(bytes, Base64.NO_WRAP)
    }

    private fun isPlain(file: File): Boolean {
        val header = ByteArray(15)
        val read = file.inputStream().use { it.read(header) }
        return read == header.size && String(header, Charsets.US_ASCII) == "SQLite format 3"
    }

    private fun store(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
}
