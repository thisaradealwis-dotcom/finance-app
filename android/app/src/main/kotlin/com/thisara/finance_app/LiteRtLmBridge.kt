package com.thisara.finance_app

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Optional, user-supplied local model runtime. It never downloads model files
 * and never receives raw ledger rows or user-entered merchant/category text.
 */
class LiteRtLmBridge(private val context: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val modelFile = File(context.filesDir, "models/advisor.litertlm")
    private var engine: Engine? = null
    private var conversation: com.google.ai.edge.litertlm.Conversation? = null

    fun status(): String {
        if (Build.VERSION.SDK_INT < 24) return "unsupported_android_version"
        if (!modelFile.isFile || modelFile.length() <= 0L) return "model_not_installed"
        val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memory = ActivityManager.MemoryInfo()
        activityManager.getMemoryInfo(memory)
        // Conservative screening only; passing does not guarantee a model fits.
        if (memory.totalMem < 6L * 1024L * 1024L * 1024L ||
            activityManager.memoryClass < 512 ||
            memoryFileBytes() < modelFile.length() + 512L * 1024L * 1024L
        ) return "device_not_eligible"
        return "ready"
    }

    fun explain(prompt: String, callback: (String?, String) -> Unit) {
        if (prompt.isBlank() || prompt.length > 6000) {
            callback(null, "invalid_input")
            return
        }
        val currentStatus = status()
        if (currentStatus != "ready") {
            callback(null, currentStatus)
            return
        }
        scope.launch {
            try {
                val answer: String = withContext(Dispatchers.IO) {
                    if (engine == null) {
                        com.google.ai.edge.litertlm.Engine.setNativeMinLogSeverity(
                            com.google.ai.edge.litertlm.LogSeverity.ERROR
                        )
                        val created = Engine(
                            EngineConfig(
                                modelPath = modelFile.absolutePath,
                                backend = Backend.CPU(),
                                cacheDir = context.cacheDir.absolutePath,
                            )
                        )
                        created.initialize()
                        engine = created
                        conversation = created.createConversation()
                    }
                    conversation!!.sendMessage(prompt).toString()
                }
                callback(answer, if (answer.isBlank()) "empty_response" else "success")
            } catch (_: Exception) {
                callback(null, "failed")
            }
        }
    }

    private fun memoryFileBytes(): Long {
        return try {
            val stat = android.os.StatFs(context.filesDir.absolutePath)
            stat.availableBytes
        } catch (_: Exception) {
            0L
        }
    }

    fun close() {
        scope.cancel()
        runCatching { conversation?.close() }
        runCatching { engine?.close() }
        conversation = null
        engine = null
    }
}
