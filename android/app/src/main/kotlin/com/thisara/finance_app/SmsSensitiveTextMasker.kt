package com.thisara.finance_app

/** Minimises candidate SMS text before it is encrypted and staged. */
internal object SmsSensitiveTextMasker {
    private val amountPattern = Regex(
        "\\b(?:LKR|Rs\\.?)\\s*[\\d,]+(?:\\.\\d{1,2})?",
        RegexOption.IGNORE_CASE,
    )

    fun mask(input: String): String {
        var text = Regex("https?://\\S+", RegexOption.IGNORE_CASE).replace(input, "[link]")
        val amounts = mutableListOf<String>()
        text = amountPattern.replace(text) {
            amounts.add(it.value)
            "§AMOUNT${amounts.lastIndex}§"
        }
        // Contact details and references are not needed for financial parsing.
        text = Regex("[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", RegexOption.IGNORE_CASE)
            .replace(text, "[email]")
        text = Regex(
            "(?<!\\d)(?:\\+?94[ .-]?)?0?\\d{2}[ .-]?\\d{3}[ .-]?\\d{4}(?!\\d)",
        ).replace(text, "[phone]")
        // Mask references containing letters and digits, then standalone long numbers.
        text = Regex("(?<![A-Za-z0-9])[A-Za-z0-9-]{3,}\\d{4,}[A-Za-z0-9-]*(?![A-Za-z0-9])")
            .replace(text, "[reference]")
        text = Regex("(?<![A-Za-z])\\d{4,}(?![A-Za-z])").replace(text, "[number]")
        amounts.forEachIndexed { index, amount ->
            text = text.replace("§AMOUNT${index}§", amount)
        }
        return text.take(1000)
    }
}
