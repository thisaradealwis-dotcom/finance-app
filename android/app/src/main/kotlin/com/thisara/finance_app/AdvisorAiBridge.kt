package com.thisara.finance_app

import android.content.Context
import android.os.Build
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Generation
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.runBlocking

/**
 * Local-only model bridge for the Advisor.
 *
 * The caller may pass the user's question for intent interpretation. Financial
 * ledger rows, balances, account identifiers and merchant history are never
 * passed to either model. All financial calculations remain in Dart.
 */
class AdvisorAiBridge(context: Context) {
    private val appContext = context.applicationContext
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val modelFile = File(appContext.filesDir, "advisor_models/selected.litertlm")
    private var liteRtEngine: Engine? = null
    private var loadedModelLength = -1L
    private var loadedModelModified = -1L

    fun geminiStatus(): Map<String, Any> {
        if (Build.VERSION.SDK_INT < 26) {
            return mapOf("status" to "unsupported", "available" to false)
        }
        return try {
            val model = Generation.getClient()
            val status = try { runBlocking { model.checkStatus() } } finally { model.close() }
            val label = when (status) {
                FeatureStatus.AVAILABLE -> "available"
                FeatureStatus.DOWNLOADABLE -> "downloadable"
                FeatureStatus.DOWNLOADING -> "downloading"
                else -> "unavailable"
            }
            mapOf("status" to label, "available" to (status == FeatureStatus.AVAILABLE))
        } catch (_: Exception) {
            mapOf("status" to "unavailable", "available" to false)
        }
    }

    fun downloadGemini(): Map<String, Any> {
        if (Build.VERSION.SDK_INT < 26) {
            return mapOf("status" to "unsupported", "available" to false)
        }
        return try {
            val model = Generation.getClient()
            val status = try {
                runBlocking {
                    model.download().collect { /* Progress is intentionally not logged. */ }
                    model.checkStatus()
                }
            } finally {
                model.close()
            }
            val available = status == FeatureStatus.AVAILABLE
            mapOf("status" to if (available) "available" else "unavailable", "available" to available)
        } catch (_: Exception) {
            mapOf("status" to "download_failed", "available" to false)
        }
    }

    fun generateWithGemini(prompt: String): String {
        require(Build.VERSION.SDK_INT >= 26) { "Gemini Nano requires Android 8.0 or newer." }
        require(prompt.isNotBlank() && prompt.length <= MAX_PROMPT_CHARS) { "The local AI request is empty or too long." }
        val model = Generation.getClient()
        return try {
            runBlocking {
                check(model.checkStatus() == FeatureStatus.AVAILABLE) {
                    "Gemini Nano is not available on this device. Check its availability first."
                }
                model.generateContent(prompt).candidates.firstOrNull()?.text.orEmpty()
            }.take(MAX_RESPONSE_CHARS)
        } finally {
            model.close()
        }
    }

    fun liteRtStatus(): Map<String, Any> = mapOf(
        "status" to if (modelFile.isFile && modelFile.length() > 0L) "model_ready" else "model_missing",
        "available" to (modelFile.isFile && modelFile.length() > 0L),
        "modelBytes" to if (modelFile.isFile) modelFile.length() else 0L,
    )

    fun generateWithLiteRt(prompt: String): String {
        require(prompt.isNotBlank() && prompt.length <= MAX_PROMPT_CHARS) {
            "The local AI request is empty or too long."
        }
        check(modelFile.isFile && modelFile.length() > 0L) {
            "Import a compatible .litertlm model before using LiteRT-LM."
        }
        return runBlocking {
            val engine = ensureLiteRtEngine()
            val conversationConfig = ConversationConfig(
                systemInstruction = Contents.of(
                    "You are a question-intent parser for a private finance app. " +
                        "Return only the requested compact JSON. Never calculate or invent financial values."
                ),
                maxOutputToken = 128,
            )
            engine.createConversation(conversationConfig).use { conversation ->
                conversation.sendMessage(prompt).toString()
            }
        }.take(MAX_RESPONSE_CHARS)
    }

    /** Keep the expensive model weights loaded between questions. */
    private suspend fun ensureLiteRtEngine(): Engine {
        val currentLength = modelFile.length()
        val currentModified = modelFile.lastModified()
        val existing = liteRtEngine
        if (existing != null &&
            loadedModelLength == currentLength &&
            loadedModelModified == currentModified
        ) {
            return existing
        }

        closeLiteRtEngine()
        val engine = Engine(
            EngineConfig(
                modelPath = modelFile.absolutePath,
                backend = Backend.CPU(),
                cacheDir = appContext.cacheDir.absolutePath,
            )
        )
        try {
            engine.initialize()
            liteRtEngine = engine
            loadedModelLength = currentLength
            loadedModelModified = currentModified
            return engine
        } catch (error: Throwable) {
            try { engine.close() } catch (_: Exception) { }
            throw error
        }
    }

    private fun closeLiteRtEngine() {
        try { liteRtEngine?.close() } catch (_: Exception) { }
        liteRtEngine = null
        loadedModelLength = -1L
        loadedModelModified = -1L
    }

    fun execute(method: String, arguments: Any?, callback: (Result<Any?>) -> Unit) {
        executor.execute {
            val result = try {
                val values = arguments as? Map<*, *> ?: emptyMap<Any?, Any?>()
                val value = when (method) {
                    "geminiStatus" -> geminiStatus()
                    "geminiDownload" -> downloadGemini()
                    "geminiGenerate" -> generateWithGemini(values["prompt"] as? String ?: "")
                    "liteRtStatus" -> liteRtStatus()
                    "liteRtGenerate" -> generateWithLiteRt(values["prompt"] as? String ?: "")
                    else -> throw NotImplementedError("Unsupported Advisor AI method")
                }
                Result.success(value)
            } catch (error: Throwable) {
                Result.failure(error)
            }
            callback(result)
        }
    }

    /** Load the newly imported model once before replacing the previous file. */
    fun validateImportedModel(): Boolean {
        val future = executor.submit<Boolean> {
            runBlocking {
                val engine = ensureLiteRtEngine()
                val config = ConversationConfig(
                    systemInstruction = Contents.of(
                        "You are validating a local text model. Return exactly one JSON object " +
                            "with keys intent and category. Use intent unknown and an empty category."
                    ),
                    maxOutputToken = 128,
                )
                val output = engine.createConversation(config).use { conversation ->
                    conversation.sendMessage(
                        """Return {"intent":"unknown","category":""}."""
                    ).toString()
                }
                check(output.contains("\"intent\"") && output.contains("\"unknown\"")) {
                    "The model did not return the expected structured smoke-test response."
                }
                true
            }
        }
        return try {
            future.get(180, TimeUnit.SECONDS)
        } catch (error: Exception) {
            future.cancel(true)
            throw error
        }
    }

    fun modelImported() {
        executor.execute { closeLiteRtEngine() }
    }

    fun close() {
        try {
            // Queue native model cleanup after any in-flight inference.
            executor.execute { closeLiteRtEngine() }
            executor.shutdown()
        } catch (_: Exception) {
            executor.shutdownNow()
        }
    }

    companion object {
        private const val MAX_PROMPT_CHARS = 6000
        private const val MAX_RESPONSE_CHARS = 4000
    }
}
