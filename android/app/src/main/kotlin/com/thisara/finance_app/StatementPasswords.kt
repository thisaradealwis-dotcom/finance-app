package com.thisara.finance_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Statement passwords the user asked to keep. They are encrypted with a key
 * that cannot leave this phone, and are never sent back to the screens or put
 * in a backup.
 */
class StatementPasswords(private val context: Context) {
    private val alias = "statement-passwords"

    private fun store() = context.getSharedPreferences("statement_passwords", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keys.getKey(alias, null) as SecretKey?)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build())
        return generator.generateKey()
    }

    private fun saved(): Set<String> = store().getStringSet("items", emptySet()) ?: emptySet()

    /** The passwords that can still be read. A damaged one is skipped. */
    fun all(): List<String> = saved().mapNotNull { item ->
        try {
            val (iv, data) = item.split(":").map { Base64.decode(it, Base64.NO_WRAP) }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(data), Charsets.UTF_8)
        } catch (e: Exception) {
            null
        }
    }

    fun add(password: String) {
        if (password.isEmpty() || password in all()) return
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val data = cipher.doFinal(password.toByteArray(Charsets.UTF_8))
        val item = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(data, Base64.NO_WRAP)
        store().edit().putStringSet("items", saved() + item).apply()
    }

    fun count() = saved().size

    fun clear() {
        store().edit().clear().apply()
    }
}
