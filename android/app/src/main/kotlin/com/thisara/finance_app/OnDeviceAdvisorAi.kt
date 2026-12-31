package com.thisara.finance_app

import android.content.Context
import android.os.Build
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Generation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Optional, strictly on-device intent classification.
 *
 * Only the user's question is passed to the local model. Financial records,
 * balances, account names, transaction descriptions and IDs never enter a
 * model prompt. The model returns one allowlisted intent; Dart performs every
 * financial calculation using the deterministic ledger engines.
 */
internal class OnDeviceAdvisorAi(private val context: Context) {
    companion object {
        private val ALLOWED_INTENTS = setOf(
            "overdue", "upcoming_bills", "transfers", "recurring", "unusual",
            "debt", "forecast", "spending_trend", "last_month", "this_month",
            "category_spending", "largest_category", "income", "expenses",
            "cashflow", "unknown",
        )
        private const val MAX_QUESTION_LENGTH = 500
    }

    private val gemini by lazy {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Generation.getClient() else null
    }

    private var liteRtEngine: Engine? = null
    private var liteRtConversation: com.google.ai.edge.litertlm.Conversation? = null
    private var liteRtModelName: String? = null

    suspend fun status(): Map<String, Any?> = withContext(Dispatchers.IO) {
        val geminiStatus = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            "unsupported_android_version"
        } else {
            try {
                when (gemini!!.checkStatus()) {
                    FeatureStatus.AVAILABLE -> "available"
                    FeatureStatus.DOWNLOADABLE -> "downloadable"
                    FeatureStatus.DOWNLOADING -> "downloading"
                    FeatureStatus.UNAVAILABLE -> "unavailable"
                    else -> "unknown"
                }
            } catch (_: Exception) {
                "unavailable"
            }
        }
        mapOf(
            "geminiNano" to geminiStatus,
            "liteRtLm" to if (liteRtConversation == null) "model_not_loaded" else "ready",
            "liteRtModelName" to liteRtModelName,
            "preferredBackend" to when {
                geminiStatus == "available" -> "Gemini Nano"
                liteRtConversation != null -> "LiteRT-LM"
                else -> "deterministic"
            },
        )
    }

    suspend fun downloadGemini(): String = withContext(Dispatchers.IO) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return@withContext "unsupported_android_version"
        val client = gemini ?: return@withContext "unavailable"
        try {
            val current = client.checkStatus()
            if (current == FeatureStatus.AVAILABLE) return@withContext "available"
            if (current == FeatureStatus.UNAVAILABLE) return@withContext "unavailable"
            if (current == FeatureStatus.DOWNLOADING) return@withContext "downloading"
            if (current != FeatureStatus.DOWNLOADABLE) return@withContext "unknown"
            client.download().collect { /* AICore manages the model download. */ }
            when (client.checkStatus()) {
                FeatureStatus.AVAILABLE -> "available"
                FeatureStatus.DOWNLOADING -> "downloading"
                FeatureStatus.DOWNLOADABLE -> "downloadable"
                else -> "unavailable"
            }
        } catch (_: Exception) {
            "download_failed"
        }
    }

    suspend fun loadLiteRtModel(modelPath: String): String = withContext(Dispatchers.IO) {
        val file = File(modelPath)
        require(file.isFile && file.extension.equals("litertlm", ignoreCase = true)) {
            "Select a valid .litertlm model file."
        }
        closeLiteRt()
        val engine = Engine(
            EngineConfig(
                modelPath = file.absolutePath,
                backend = Backend.CPU(),
                cacheDir = context.cacheDir.absolutePath,
            ),
        )
        try {
            engine.initialize()
            val conversation = engine.createConversation()
            liteRtEngine = engine
            liteRtConversation = conversation
            liteRtModelName = file.name
            "ready"
        } catch (error: Throwable) {
            try { engine.close() } catch (_: Exception) { }
            throw error
        }
    }

    suspend fun classify(question: String): Map<String, String?> = withContext(Dispatchers.IO) {
        val safeQuestion = question.trim().take(MAX_QUESTION_LENGTH)
        if (safeQuestion.isEmpty()) return@withContext mapOf("intent" to "unknown", "backend" to "none")

        val prompt = classificationPrompt(safeQuestion)
        val nano = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) gemini else null
        if (nano != null) {
            try {
                if (nano.checkStatus() == FeatureStatus.AVAILABLE) {
                    val response = nano.generateContent(prompt)
                    val intent = allowlistedIntent(response.candidates.firstOrNull()?.text.orEmpty())
                    if (intent != null) return@withContext mapOf("intent" to intent, "backend" to "Gemini Nano")
                }
            } catch (_: Exception) {
                // Fall through to a user-imported LiteRT-LM model or local rules.
            }
        }

        val conversation = liteRtConversation
        if (conversation != null) {
            try {
                val response = conversation.sendMessage(prompt)
                val intent = allowlistedIntent(response.toString())
                if (intent != null) return@withContext mapOf("intent" to intent, "backend" to "LiteRT-LM")
            } catch (_: Exception) {
                // A model error never blocks the deterministic question service.
            }
        }
        mapOf("intent" to null, "backend" to "deterministic")
    }

    fun close() {
        closeLiteRt()
    }

    private fun closeLiteRt() {
        try { liteRtConversation?.close() } catch (_: Exception) { }
        try { liteRtEngine?.close() } catch (_: Exception) { }
        liteRtConversation = null
        liteRtEngine = null
        liteRtModelName = null
    }

    private fun classificationPrompt(question: String): String = """
        You classify a user's question for a private personal-finance application.
        Do not answer the question. Do not calculate or infer any financial facts.
        Return exactly one token from this list:
        overdue, upcoming_bills, transfers, recurring, unusual, debt, forecast,
        spending_trend, last_month, this_month, category_spending,
        largest_category, income, expenses, cashflow, unknown.
        Use unknown if the intent is ambiguous or outside this list.
        The question may use natural English phrasing. Select the closest intent.
        No tools, no actions, no explanations, no punctuation.
        User question: $question
    """.trimIndent()

    private fun allowlistedIntent(raw: String): String? {
        val tokens = raw.lowercase()
            .replace(Regex("[^a-z_\\s]"), " ")
            .split(Regex("\\s+"))
        return tokens.firstOrNull { it in ALLOWED_INTENTS }
    }
}
