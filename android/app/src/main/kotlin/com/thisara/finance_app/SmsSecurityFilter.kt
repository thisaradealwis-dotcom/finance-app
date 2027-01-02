package com.thisara.finance_app

import java.text.Normalizer
import java.util.Locale

/** Conservative exclusion for authentication and payment-security SMS before staging. */
internal object SmsSecurityFilter {
    private val credentialTerms = Regex(
        "(?:\\b(?:otp|one[\\s-]*time(?:[\\s-]*(?:password|passcode|pin|code))?|verification|" +
            "verify|authentication|auth(?:entication)?|passcode|security[\\s-]*(?:code|token|pin)|" +
            "pin(?:[\\s-]*code)?|cvv|cvc|password|passphrase|login|log[\\s-]*in|" +
            "internet[\\s-]*banking|mobile[\\s-]*banking|transaction[\\s-]*(?:code|password|approval)|" +
            "approve[\\s-]+(?:this[\\s-]+|the[\\s-]+)?(?:transaction|payment)|" +
            "do[\\s-]+not[\\s-]+share|never[\\s-]+share|share[\\s-]+this[\\s-]+code|" +
            "valid[\\s-]+for|expires?[\\s-]+in)\\b|" +
            "රහස්[\\s-]*අංකය|මුරපදය|ආරක්ෂක[\\s-]*කේතය|තහවුරු[\\s-]*කිරීමේ[\\s-]*කේතය|" +
            "ஒருமுறை[\\s-]*கடவுச்சொல்|சரிபார்ப்பு[\\s-]*குறியீடு|கடவுச்சொல்|பாதுகாப்பு[\\s-]*குறியீடு)",
        RegexOption.IGNORE_CASE,
    )
    private val numericCode = Regex("(?<!\\d)\\d{4,8}(?!\\d)")
    private val codeContext = Regex(
        "\\b(?:code|digits|number|verify|verification|authenticate|authorise|authorize|" +
            "login|sign[ -]?in|secure|security|confirm|valid|expires?|share|banking)\\b",
        RegexOption.IGNORE_CASE,
    )

    fun isSensitive(body: String): Boolean {
        val normalized = Normalizer.normalize(body, Normalizer.Form.NFKC)
            .lowercase(Locale.ROOT)
            .replace(Regex("[\\u200B-\\u200F\\uFEFF]"), "")
        if (credentialTerms.containsMatchIn(normalized)) return true
        return numericCode.containsMatchIn(normalized) && codeContext.containsMatchIn(normalized)
    }
}
