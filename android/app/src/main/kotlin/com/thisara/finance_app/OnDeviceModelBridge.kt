package com.thisara.finance_app

/**
 * Runtime-neutral contract. The core APK has no Gemini dependency; the Gemini
 * flavor supplies an implementation through a flavor-only source set.
 */
interface OnDeviceModelBridge {
    fun status(callback: (String) -> Unit)
    fun download(callback: (String) -> Unit)
    fun explain(prompt: String, callback: (String?, String) -> Unit)
    fun close()
}
