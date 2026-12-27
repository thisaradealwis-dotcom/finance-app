package com.thisara.finance_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec

/** Wraps the SQLCipher key with a non-exportable Android Keystore AES key. */
object DeviceDbKeyStore {
    private const val alias = "finance.database.key.wrap.v1"
    private const val preferences = "finance_database_key_v1"
    private const val nonceName = "nonce"
    private const val cipherName = "ciphertext"

    fun save(context: Context, encodedKey: String) {
        val rawKey = Base64.decode(encodedKey, Base64.NO_WRAP)
        require(rawKey.size == 32) { "Database key must be 256 bits" }
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (!keyStore.containsAlias(alias)) {
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            generator.init(
                KeyGenParameterSpec.Builder(
                    alias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setRandomizedEncryptionRequired(true)
                    .setUserAuthenticationRequired(false)
                    .build(),
            )
            generator.generateKey()
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, keyStore.getKey(alias, null))
        val encrypted = cipher.doFinal(rawKey)
        val saved = context.getSharedPreferences(preferences, Context.MODE_PRIVATE).edit()
            .putString(nonceName, Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
            .putString(cipherName, Base64.encodeToString(encrypted, Base64.NO_WRAP))
            .commit()
        check(saved) { "Could not persist wrapped database key" }
    }

    fun load(context: Context): String? {
        val prefs = context.getSharedPreferences(preferences, Context.MODE_PRIVATE)
        val nonce = prefs.getString(nonceName, null) ?: return null
        val encrypted = prefs.getString(cipherName, null) ?: return null
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val wrappingKey = keyStore.getKey(alias, null) ?: return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            wrappingKey,
            GCMParameterSpec(128, Base64.decode(nonce, Base64.NO_WRAP)),
        )
        val rawKey = cipher.doFinal(Base64.decode(encrypted, Base64.NO_WRAP))
        require(rawKey.size == 32) { "Stored database key is invalid" }
        return Base64.encodeToString(rawKey, Base64.NO_WRAP)
    }
}
