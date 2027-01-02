package com.thisara.finance_app

import java.nio.charset.StandardCharsets
import java.security.KeyPairGenerator
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test

class SmsStagingCryptoTest {
    private fun keyPair() = KeyPairGenerator.getInstance("RSA").apply {
        initialize(2048)
    }.generateKeyPair()

    @Test
    fun encryptedEnvelopeRoundTrips() {
        val pair = keyPair()
        val message = """{"id":"00112233445566778899aabbccddeeff","sender":"BANK","body":"Rs. 1250.00","receivedAt":123456789}"""
            .toByteArray(StandardCharsets.UTF_8)
        val envelope = SmsStagingCrypto.encrypt(message, pair.public)
        assertArrayEquals(message, SmsStagingCrypto.decrypt(envelope, pair.private))
    }

    @Test
    fun envelopeDoesNotContainPlaintext() {
        val pair = keyPair()
        val message = "BANK Rs. 1250.00 masked financial SMS".toByteArray(StandardCharsets.UTF_8)
        val envelope = SmsStagingCrypto.encrypt(message, pair.public)
        assertFalse(String(envelope, StandardCharsets.ISO_8859_1).contains("BANK"))
        assertFalse(String(envelope, StandardCharsets.ISO_8859_1).contains("1250.00"))
    }

    @Test
    fun tamperedCiphertextFailsAuthentication() {
        val pair = keyPair()
        val envelope = SmsStagingCrypto.encrypt("synthetic".toByteArray(), pair.public)
        envelope[envelope.lastIndex] = (envelope.last().toInt() xor 1).toByte()
        assertThrows(Exception::class.java) {
            SmsStagingCrypto.decrypt(envelope, pair.private)
        }
    }

    @Test
    fun wrongPrivateKeyCannotDecryptEnvelope() {
        val recipient = keyPair()
        val other = keyPair()
        val envelope = SmsStagingCrypto.encrypt("synthetic".toByteArray(), recipient.public)
        assertThrows(Exception::class.java) {
            SmsStagingCrypto.decrypt(envelope, other.private)
        }
    }

    @Test
    fun malformedAndUnknownVersionsFailClosed() {
        val pair = keyPair()
        assertThrows(IllegalArgumentException::class.java) {
            SmsStagingCrypto.decrypt(byteArrayOf(1, 2, 3), pair.private)
        }
        val envelope = SmsStagingCrypto.encrypt("synthetic".toByteArray(), pair.public)
        envelope[3] = 0x32
        assertThrows(IllegalArgumentException::class.java) {
            SmsStagingCrypto.decrypt(envelope, pair.private)
        }
    }
}
