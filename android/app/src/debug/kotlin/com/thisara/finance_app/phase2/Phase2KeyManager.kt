package com.thisara.finance_app.phase2

import android.app.KeyguardManager
import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import javax.crypto.SecretKeyFactory
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Disposable Phase 2 proof-of-concept only.
 *
 * This class is deliberately not wired to Store or finance.db. It demonstrates
 * a device-authentication-bound Android Keystore wrapping key for a random
 * SQLCipher database key. Never persist the SQLCipher key in preferences.
 */
class Phase2KeyManager(private val context: Context) {
    companion object {
        const val KEY_ALIAS = "finance.phase2.poc.wrap.v1"
        private const val KEYSTORE = "AndroidKeyStore"
        private const val AUTH_WINDOW_SECONDS = 30
        private const val GCM_TAG_BITS = 128
        private const val STATE_PREFS = "phase2_poc_key_state"
        private const val KEY_PROVISIONED = "wrapping_key_provisioned"
        private val ENVELOPE_AAD = "finance.phase2.poc.dek.v1".toByteArray(Charsets.UTF_8)
    }

    data class Envelope(val version: Int, val iv: ByteArray, val ciphertext: ByteArray)

    fun requireSecureDeviceCredential() {
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        check(keyguard.isDeviceSecure) {
            "A secure device PIN, pattern, or password is required; refusing to create or use the wrapping key."
        }
    }

    fun createOrLoadAuthenticationBoundKey(): SecretKey {
        requireSecureDeviceCredential()
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val state = context.getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE)
        check(!state.getBoolean(KEY_PROVISIONED, false)) {
            "The previously provisioned Keystore key is missing; refusing to generate a replacement."
        }

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        val builder = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setUserAuthenticationRequired(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            builder.setInvalidatedByBiometricEnrollment(true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                AUTH_WINDOW_SECONDS,
                KeyProperties.AUTH_DEVICE_CREDENTIAL or KeyProperties.AUTH_BIOMETRIC_STRONG,
            )
        } else {
            @Suppress("DEPRECATION")
            builder.setUserAuthenticationValidityDurationSeconds(AUTH_WINDOW_SECONDS)
        }
        generator.init(builder.build())
        val generated = generator.generateKey()
        if (!state.edit().putBoolean(KEY_PROVISIONED, true).commit()) {
            store.deleteEntry(KEY_ALIAS)
            throw IllegalStateException("Could not persist POC key state; key creation was rolled back.")
        }
        return generated
    }

    fun isAuthenticationBound(key: SecretKey): Boolean {
        val factory = SecretKeyFactory.getInstance(key.algorithm, KEYSTORE)
        val info = factory.getKeySpec(key, KeyInfo::class.java) as KeyInfo
        return info.isUserAuthenticationRequired
    }

    /** Encrypts a random SQLCipher DEK; ciphertext and IV may be stored, key may not. */
    fun wrapDek(dek: ByteArray): Envelope {
        require(dek.size == 32) { "The SQLCipher DEK must be 256 bits." }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, createOrLoadAuthenticationBoundKey())
        cipher.updateAAD(ENVELOPE_AAD)
        return Envelope(1, cipher.iv.copyOf(), cipher.doFinal(dek))
    }

    /** Requires a successful device-authentication event inside the key's auth window. */
    fun unwrapDek(envelope: Envelope): ByteArray {
        require(envelope.version == 1 && envelope.iv.size == 12) { "Unsupported key envelope." }
        val key = createOrLoadAuthenticationBoundKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, envelope.iv))
        cipher.updateAAD(ENVELOPE_AAD)
        return cipher.doFinal(envelope.ciphertext)
    }

    /** Explicit POC reset; never call automatically after key errors. */
    fun deletePocKey() {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        store.deleteEntry(KEY_ALIAS)
        context.getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE)
            .edit().remove(KEY_PROVISIONED).commit()
    }

    /** Debug-only failure simulation: removes the alias but preserves its provisioned marker. */
    fun simulateMissingKeyForPoc() {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        store.deleteEntry(KEY_ALIAS)
    }

    fun isInvalidated(error: Throwable): Boolean =
        generateSequence(error) { it.cause }.any { it is KeyPermanentlyInvalidatedException }
}
