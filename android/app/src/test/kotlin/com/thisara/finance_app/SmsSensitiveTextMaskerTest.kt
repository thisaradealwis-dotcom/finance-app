package com.thisara.finance_app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsSensitiveTextMaskerTest {
    @Test fun preservesAmountsButMasksUrlsAndIdentifiers() {
        val masked = SmsSensitiveTextMasker.mask(
            "Card 1234 5678 9012 3456 ref ABC123456 auth 987654 paid Rs. 12,345.00 https://bank.test/x",
        )
        assertTrue(masked.contains("Rs. 12,345.00"))
        assertTrue(masked.contains("[link]"))
        assertTrue(masked.contains("[reference]"))
        assertTrue(masked.contains("[number]"))
        assertFalse(masked.contains("1234 5678 9012 3456"))
        assertFalse(masked.contains("ABC123456"))
        assertFalse(masked.contains("987654"))
        assertFalse(masked.contains("https://bank.test"))
        val contacts = SmsSensitiveTextMasker.mask(
            "Contact +94 77 123 4567 or support@example.test about Rs. 250.00",
        )
        assertTrue(contacts.contains("[phone]"))
        assertTrue(contacts.contains("[email]"))
        assertTrue(contacts.contains("Rs. 250.00"))
        assertFalse(contacts.contains("+94 77 123 4567"))
        assertFalse(contacts.contains("support@example.test"))
    }
}
