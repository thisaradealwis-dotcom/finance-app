package com.thisara.finance_app

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.system.Os
import android.util.Base64
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Device-bound wrapper for the SQLCipher database key.
 *
 * The database DEK is never persisted in plaintext. The wrapped envelope is
 * stored in noBackupFilesDir and is intentionally excluded from Android cloud
 * backup. Cross-device recovery is handled by the separate encrypted backup.
 */
internal class DatabaseKeyException(val errorCode: String) : Exception(errorCode)

internal class DatabaseKeyManager(private val context: Context) {
    companion object {
        private const val KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "finance.database.wrap.v1"
        private const val STATE_PREFS = "finance_database_key_state"
        private const val INITIALIZED = "database_initialized"
        private const val ENVELOPE_FILE = "finance-database-key-v1.json"
        private const val ENVELOPE_MAGIC = "FINANCE_DATABASE_KEY"
        private const val ENVELOPE_VERSION = 1
        private const val AUTH_WINDOW_SECONDS = 30
        private const val GCM_TAG_BITS = 128
        private val AAD = "$ENVELOPE_MAGIC|$ENVELOPE_VERSION".toByteArray(Charsets.UTF_8)
    }

    private val envelopeFile: File
        get() = File(context.noBackupFilesDir, ENVELOPE_FILE)

    /**
     * Returns a base64 DEK only after device credential authentication.
     * Existing plaintext finance.db files are never opened or overwritten.
     */
    fun openKey(databaseExists: Boolean): String {
        val initialized = context.getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE)
            .getBoolean(INITIALIZED, false)

        if (!envelopeFile.exists() && initialized) {
            throw DatabaseKeyException("database_key_unavailable")
        }
        if (!envelopeFile.exists() && databaseExists) {
            if (!isPlaintextLegacyDatabase()) {
                // An encrypted database with a missing envelope must never receive
                // a replacement key.
                throw DatabaseKeyException("database_key_unavailable")
            }
            requireDeviceCredential()
            return createKey(migrationPending = true)
        }
        if (envelopeFile.exists() && !databaseExists &&
            (initialized || envelopeInitialized())
        ) {
            throw DatabaseKeyException("database_missing")
        }

        requireDeviceCredential()
        return if (envelopeFile.exists()) unwrapExistingKey() else createFirstKey()
    }

    /** Called only after SQLCipher has opened the database successfully. */
    fun markInitialized() {
        check(envelopeFile.exists()) { "Database key envelope is missing." }
        val envelope = JSONObject(envelopeFile.readText(Charsets.UTF_8))
        check(envelope.optString("magic") == ENVELOPE_MAGIC)
        check(envelope.optInt("version") == ENVELOPE_VERSION)
        envelope.put("initialized", true)
        envelope.put("migration_pending", false)
        writeEnvelopeAtomically(envelope.toString())
        check(
            context.getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(INITIALIZED, true)
                .commit()
        ) { "Could not persist database initialization state." }
    }

    fun isMigrationPending(): Boolean {
        if (!envelopeFile.exists()) return false
        val envelope = JSONObject(envelopeFile.readText(Charsets.UTF_8))
        check(envelope.optString("magic") == ENVELOPE_MAGIC)
        check(envelope.optInt("version") == ENVELOPE_VERSION)
        return envelope.optBoolean("migration_pending", false)
    }

    private fun isPlaintextLegacyDatabase(): Boolean {
        val database = context.getDatabasePath("finance.db")
        if (!database.isFile || database.length() < 16L) return false
        return try {
            database.inputStream().use { input ->
                val header = ByteArray(16)
                var offset = 0
                while (offset < header.size) {
                    val count = input.read(header, offset, header.size - offset)
                    if (count <= 0) return false
                    offset += count
                }
                header.contentEquals("SQLite format 3\u0000".toByteArray(Charsets.US_ASCII))
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun envelopeInitialized(): Boolean {
        return try {
            val envelope = JSONObject(envelopeFile.readText(Charsets.UTF_8))
            check(envelope.optString("magic") == ENVELOPE_MAGIC)
            check(envelope.optInt("version") == ENVELOPE_VERSION)
            envelope.optBoolean("initialized", false)
        } catch (error: Exception) {
            throw IllegalStateException("The database key envelope is invalid.", error)
        }
    }

    private fun createFirstKey(): String = createKey(migrationPending = false)

    private fun createKey(migrationPending: Boolean): String {
        val store = keyStore()
        // No active envelope exists. A stale alias can only be an interrupted
        // first setup; encrypted databases without an envelope are rejected
        // before this method is reached.
        if (store.containsAlias(KEY_ALIAS)) store.deleteEntry(KEY_ALIAS)

        val dek = ByteArray(32).also(SecureRandom()::nextBytes)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, createWrappingKey())
            cipher.updateAAD(AAD)
            val ciphertext = cipher.doFinal(dek)
            val envelope = JSONObject()
                .put("magic", ENVELOPE_MAGIC)
                .put("version", ENVELOPE_VERSION)
                .put("initialized", false)
                .put("migration_pending", migrationPending)
                .put("iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
                .put("ciphertext", Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                .toString()
            writeEnvelopeAtomically(envelope)
            return Base64.encodeToString(dek, Base64.NO_WRAP)
        } catch (error: Exception) {
            keyStore().deleteEntry(KEY_ALIAS)
            throw IllegalStateException("Could not securely initialise the database key.", error)
        } finally {
            dek.fill(0)
        }
    }

    private fun unwrapExistingKey(): String {
        try {
            val envelope = JSONObject(envelopeFile.readText(Charsets.UTF_8))
            check(envelope.optString("magic") == ENVELOPE_MAGIC)
            check(envelope.optInt("version") == ENVELOPE_VERSION)
            val iv = Base64.decode(envelope.getString("iv"), Base64.NO_WRAP)
            val ciphertext = Base64.decode(envelope.getString("ciphertext"), Base64.NO_WRAP)
            check(iv.size == 12 && ciphertext.size == 48)

            val key = keyStore().getKey(KEY_ALIAS, null) as? SecretKey
                ?: throw IllegalStateException("The database wrapping key is unavailable.")
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            cipher.updateAAD(AAD)
            val dek = cipher.doFinal(ciphertext)
            check(dek.size == 32)
            return try {
                Base64.encodeToString(dek, Base64.NO_WRAP)
            } finally {
                dek.fill(0)
            }
        } catch (error: Exception) {
            throw IllegalStateException(
                "The database key cannot be authenticated. No replacement key was created.",
                error,
            )
        }
    }

    private fun createWrappingKey(): SecretKey {
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            KEYSTORE,
        )
        val builder = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setUserAuthenticationRequired(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            // Device-credential authentication remains valid when biometrics change.
            builder.setInvalidatedByBiometricEnrollment(false)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                AUTH_WINDOW_SECONDS,
                KeyProperties.AUTH_DEVICE_CREDENTIAL,
            )
        } else {
            @Suppress("DEPRECATION")
            builder.setUserAuthenticationValidityDurationSeconds(AUTH_WINDOW_SECONDS)
        }
        generator.init(builder.build())
        return generator.generateKey()
    }

    private fun requireDeviceCredential() {
        val manager = context.getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager
        check(manager.isDeviceSecure) {
            "A secure device PIN, pattern or password is required to protect financial records."
        }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    private fun writeEnvelopeAtomically(text: String) {
        val parent = envelopeFile.parentFile
            ?: throw IllegalStateException("Secure key storage is unavailable.")
        if (!parent.exists() && !parent.mkdirs()) {
            throw IllegalStateException("Secure key storage is unavailable.")
        }
        val temporary = File(parent, "$ENVELOPE_FILE.tmp")
        FileOutputStream(temporary).use { stream ->
            stream.write(text.toByteArray(Charsets.UTF_8))
            stream.fd.sync()
        }
        try {
            // Same-directory rename is atomic and replaces the previous envelope
            // without a delete-then-write window that could strand the database.
            Os.rename(temporary.absolutePath, envelopeFile.absolutePath)
        } catch (error: Exception) {
            temporary.delete()
            throw IllegalStateException("Could not save the database key envelope.", error)
        }
    }
}
