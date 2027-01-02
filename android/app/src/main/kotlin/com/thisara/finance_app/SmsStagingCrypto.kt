package com.thisara.finance_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.PublicKey
import java.security.spec.MGF1ParameterSpec
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource

/**
 * Per-message staging envelope. The worker receives only the public key; the
 * non-exportable private key remains in Android Keystore and is used by the
 * foreground activity when the user opens SMS review.
 *
 * Wire format: magic(4) | wrapped-key-length(2) | wrapped AES key | nonce(12) |
 * AES-GCM ciphertext+tag. Versioning is explicit and malformed input fails closed.
 */
internal object SmsStagingStorageLock {
    val lock = Any()
}

internal object SmsStagingCrypto {
    private val magic = byteArrayOf(0x46, 0x53, 0x53, 0x31) // FSS1
    private const val ALIAS = "finance.sms.staging.rsa.v1"
    private const val NONCE_BYTES = 12
    private const val TAG_BITS = 128
    private val oaep = OAEPParameterSpec(
        "SHA-256", "MGF1", MGF1ParameterSpec.SHA1, PSource.PSpecified.DEFAULT,
    )

    @Synchronized
    fun publicKey(context: Context): PublicKey {
        val store = keyStore()
        if (!store.containsAlias(ALIAS)) {
            val generator = KeyPairGenerator.getInstance("RSA", "AndroidKeyStore")
            generator.initialize(
                KeyGenParameterSpec.Builder(
                    ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setKeySize(3072)
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
                    .build(),
            )
            generator.generateKeyPair()
        }
        // Reload after generation so the certificate lookup observes the new alias.
        return keyStore().getCertificate(ALIAS)?.publicKey
            ?: error("SMS staging public key is unavailable.")
    }

    @Synchronized
    fun privateKey(): PrivateKey =
        keyStore().getKey(ALIAS, null) as? PrivateKey
            ?: error("SMS staging key is unavailable on this device.")

    /** Pure JCA operation, also used by JVM regression tests with test keys. */
    fun encrypt(plaintext: ByteArray, recipient: PublicKey): ByteArray {
        val keyGenerator = KeyGenerator.getInstance("AES").apply { init(256) }
        val aesKey = keyGenerator.generateKey()
        val nonce = ByteArray(NONCE_BYTES).also(java.security.SecureRandom()::nextBytes)
        val aes = Cipher.getInstance("AES/GCM/NoPadding")
        aes.init(Cipher.ENCRYPT_MODE, aesKey, GCMParameterSpec(TAG_BITS, nonce))
        aes.updateAAD(magic)
        val ciphertext = aes.doFinal(plaintext)

        val rsa = Cipher.getInstance("RSA/ECB/OAEPWithSHA-256AndMGF1Padding")
        rsa.init(Cipher.ENCRYPT_MODE, recipient, oaep)
        val wrapped = rsa.doFinal(aesKey.encoded)
        require(wrapped.size <= 0xffff) { "Wrapped key is too large." }
        return ByteBuffer.allocate(magic.size + 2 + wrapped.size + nonce.size + ciphertext.size)
            .order(ByteOrder.BIG_ENDIAN)
            .put(magic)
            .putShort(wrapped.size.toShort())
            .put(wrapped)
            .put(nonce)
            .put(ciphertext)
            .array()
    }

    /** Authentication failures and malformed envelopes are deliberately fatal. */
    fun decrypt(envelope: ByteArray, privateKey: PrivateKey): ByteArray {
        require(envelope.size >= magic.size + 2 + NONCE_BYTES + 16) { "SMS envelope is truncated." }
        val input = ByteBuffer.wrap(envelope).order(ByteOrder.BIG_ENDIAN)
        val header = ByteArray(magic.size).also(input::get)
        require(header.contentEquals(magic)) { "Unsupported SMS envelope version." }
        val wrappedLength = input.short.toInt() and 0xffff
        require(wrappedLength > 0 && input.remaining() >= wrappedLength + NONCE_BYTES + 16) {
            "SMS envelope is malformed."
        }
        val wrapped = ByteArray(wrappedLength).also(input::get)
        val nonce = ByteArray(NONCE_BYTES).also(input::get)
        val ciphertext = ByteArray(input.remaining()).also(input::get)

        val rsa = Cipher.getInstance("RSA/ECB/OAEPWithSHA-256AndMGF1Padding")
        rsa.init(Cipher.DECRYPT_MODE, privateKey, oaep)
        val aesBytes = rsa.doFinal(wrapped)
        require(aesBytes.size == 32) { "Unexpected SMS staging key length." }
        val aes = Cipher.getInstance("AES/GCM/NoPadding")
        aes.init(javax.crypto.Cipher.DECRYPT_MODE,
            javax.crypto.spec.SecretKeySpec(aesBytes, "AES"),
            GCMParameterSpec(TAG_BITS, nonce))
        aes.updateAAD(magic)
        return aes.doFinal(ciphertext)
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
}
