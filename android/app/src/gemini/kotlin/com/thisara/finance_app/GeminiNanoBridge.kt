package com.thisara.finance_app

import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Generation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Compiled only into the optional Gemini flavor (minSdk 26). */
class GeminiNanoBridge : OnDeviceModelBridge {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val model by lazy { Generation.getClient() }

    override fun status(callback: (String) -> Unit) {
        if (android.os.Build.VERSION.SDK_INT < 34) {
            callback("unsupported_android_version")
            return
        }
        scope.launch {
            val value = try {
                when (model.checkStatus()) {
                    FeatureStatus.AVAILABLE -> "available"
                    FeatureStatus.DOWNLOADABLE -> "downloadable"
                    FeatureStatus.DOWNLOADING -> "downloading"
                    else -> "unavailable"
                }
            } catch (_: Exception) {
                "unavailable"
            }
            callback(value)
        }
    }

    override fun download(callback: (String) -> Unit) {
        if (android.os.Build.VERSION.SDK_INT < 34) {
            callback("unsupported_android_version")
            return
        }
        scope.launch {
            val value = try {
                val terminal = model.download().first { state ->
                    state == DownloadStatus.DownloadCompleted ||
                        state is DownloadStatus.DownloadFailed
                }
                if (terminal == DownloadStatus.DownloadCompleted) "available" else "failed"
            } catch (_: Exception) {
                "failed"
            }
            callback(value)
        }
    }

    override fun explain(prompt: String, callback: (String?, String) -> Unit) {
        if (android.os.Build.VERSION.SDK_INT < 34) {
            callback(null, "unsupported_android_version")
            return
        }
        if (prompt.isBlank() || prompt.length > 6000) {
            callback(null, "invalid_input")
            return
        }
        scope.launch {
            try {
                if (model.checkStatus() != FeatureStatus.AVAILABLE) {
                    callback(null, "unavailable")
                } else {
                    val response = model.generateContent(prompt)
                    val text = response.candidates.firstOrNull()?.text.orEmpty()
                    callback(text, if (text.isBlank()) "empty_response" else "success")
                }
            } catch (_: Exception) {
                callback(null, "failed")
            }
        }
    }

    override fun close() {
        scope.cancel()
        if (this::class.java.classLoader != null) {
            // Only touch the lazy client if it was initialized.
            runCatching {
                val field = this::class.java.getDeclaredField("model")
                field.isAccessible = true
                (field.get(this) as? com.google.mlkit.genai.prompt.GenerativeModel)?.close()
            }
        }
    }
}
