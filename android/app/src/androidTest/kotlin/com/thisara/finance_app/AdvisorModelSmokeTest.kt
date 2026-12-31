package com.thisara.finance_app

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class AdvisorModelSmokeTest {
    @Test
    fun liteRtLmLoadsPinnedModelAndRunsLocalInference() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val fixture = File("/data/local/tmp/finance-advisor-test.litertlm")
        assertTrue("CI must provision the pinned LiteRT-LM test model", fixture.isFile)
        assertTrue("LiteRT-LM fixture is unexpectedly small", fixture.length() > 300L * 1024L * 1024L)

        val modelDirectory = File(context.filesDir, "advisor_models")
        assertTrue(modelDirectory.mkdirs() || modelDirectory.isDirectory)
        val model = File(modelDirectory, "selected.litertlm")
        fixture.inputStream().use { input ->
            model.outputStream().buffered().use { output -> input.copyTo(output) }
        }

        val bridge = AdvisorAiBridge(context)
        try {
            assertTrue("LiteRT-LM engine failed its model-load/inference self-test", bridge.validateImportedModel())

            val completed = CountDownLatch(1)
            val outcome = AtomicReference<Result<Any?>?>()
            bridge.execute(
                "liteRtGenerate",
                mapOf("prompt" to "Return exactly one JSON object: {\"intent\":\"unknown\",\"category\":\"\"}."),
            ) {
                outcome.set(it)
                completed.countDown()
            }
            assertTrue("LiteRT-LM inference timed out", completed.await(180, TimeUnit.SECONDS))
            val result = outcome.get()
            assertNotNull("LiteRT-LM did not return an inference result", result)
            val text = result!!.getOrThrow() as? String
            assertTrue("LiteRT-LM returned an empty response", !text.isNullOrBlank())
            assertTrue("LiteRT-LM response did not contain the intent contract", text!!.contains("intent"))
        } finally {
            bridge.close()
            model.delete()
            modelDirectory.delete()
        }
    }
}
