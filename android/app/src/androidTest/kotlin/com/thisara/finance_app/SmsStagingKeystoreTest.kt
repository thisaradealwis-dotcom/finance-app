package com.thisara.finance_app

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** Exercises the real Android Keystore provider, not a JVM software-key substitute. */
@RunWith(AndroidJUnit4::class)
class SmsStagingKeystoreTest {
    @Test
    fun androidKeystoreRsaOaepWrapsAndUnwrapsAesGcmKey() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val publicKey = SmsStagingCrypto.publicKey(context)
        val payload = """{"id":"00112233445566778899aabbccddeeff","sender":"TESTBANK","body":"Rs. 123.45","receivedAt":123456789}"""
            .toByteArray(Charsets.UTF_8)

        val envelope = SmsStagingCrypto.encrypt(payload, publicKey)
        val decrypted = SmsStagingCrypto.decrypt(envelope, SmsStagingCrypto.privateKey())

        assertArrayEquals(payload, decrypted)
        assertEquals(publicKey, SmsStagingCrypto.publicKey(context))
    }
}
