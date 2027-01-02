package com.thisara.finance_app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsSecurityFilterTest {
    @Test fun rejectsCommonEnglishOtpAndCredentialMessages() {
        listOf(
            "Your OTP is 123456 for LKR 1500. Do not share it.",
            "Verification code 123456 valid for 5 minutes. Rs. 200.00",
            "Enter your PIN to approve this transaction of LKR 500.00",
            "Never share your password or security code. Rs 100.00",
            "Your CVV is required to authenticate this payment LKR 50.00",
            "Use code 987654 to login to mobile banking for Rs. 300.00",
            "Use 123456 to complete your transaction for LKR 750.00",
            "Enter 123456 to access your account. Payment amount LKR 900.00",
        ).forEach { assertTrue("Should reject: $it", SmsSecurityFilter.isSensitive(it)) }
    }

    @Test fun rejectsSinhalaAndTamilCredentialMessages() {
        listOf(
            "ඔබගේ රහස් අංකය 123456 LKR 1000",
            "ආරක්ෂක කේතය 123456 Rs. 500",
            "சரிபார்ப்பு குறியீடு 123456 LKR 200",
            "உங்கள் கடவுச்சொல் Rs. 1500",
        ).forEach { assertTrue("Should reject multilingual security text", SmsSecurityFilter.isSensitive(it)) }
    }

    @Test fun rejectsZeroWidthAndUnicodeCompatibilityObfuscation() {
        assertTrue(SmsSecurityFilter.isSensitive("Your O\u200bTP is 123456 for LKR 250.00"))
        assertTrue(SmsSecurityFilter.isSensitive("Your verification code １２３４５６ for Rs. 100.00"))
        assertTrue(SmsSecurityFilter.isSensitive("Use 12\u200d3456 to access your account"))
    }

    @Test fun allowsOrdinaryPaymentNotifications() {
        listOf(
            "Card purchase LKR 1500.00 at Testshop",
            "Rs. 2500.00 credited to your account",
            "LKR 125.00 paid to utility account",
            "Card ending 1234 spent LKR 900.00",
            "Payment of LKR 123456.00 completed successfully",
            "Transaction reference 123456 for LKR 200.00",
        ).forEach { assertFalse("Should allow ordinary payment: $it", SmsSecurityFilter.isSensitive(it)) }
    }

    @Test fun rejectsCredentialContextWithNumericCode() {
        assertTrue(SmsSecurityFilter.isSensitive("Your code 123456 is valid for 10 minutes. LKR 200"))
        assertFalse(SmsSecurityFilter.isSensitive("Invoice number 123456 for LKR 200"))
    }
}
