package com.thisara.finance_app

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.security.keystore.UserNotAuthenticatedException
import android.database.sqlite.SQLiteDatabase as AndroidSQLiteDatabase
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.thisara.finance_app.phase2.Phase2KeyManager
import com.thisara.finance_app.phase2.Phase2SqlCipherPoc
import net.zetetic.database.sqlcipher.SQLiteDatabase
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.SecureRandom

@RunWith(AndroidJUnit4::class)
class Phase2CryptoPocTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @After
    fun cleanUp() {
        Phase2SqlCipherPoc.cleanup(context)
        Phase2KeyManager(context).deletePocKey()
        File(context.cacheDir, "phase2-sqlcipher-poc-migration").deleteRecursively()
        File(context.filesDir, "advisor_models/selected.litertlm").delete()
    }

    @Test
    fun sqlCipherCreatesEncryptedFileAndReopensOnlyWithCorrectKey() {
        val opened = Phase2SqlCipherPoc.createDisposableDatabase(context)
        val file = opened.databaseFile
        val dek = opened.dek
        opened.database.close()

        val header = file.inputStream().use { input -> ByteArray(16).also { input.read(it) } }
        assertFalse(
            "Encrypted file must not expose the ordinary SQLite file signature",
            String(header, Charsets.US_ASCII).startsWith("SQLite format 3"),
        )

        val reopened = Phase2SqlCipherPoc.openExisting(file, dek)
        reopened.rawQuery("SELECT marker FROM poc_records", null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("SYNTHETIC_PHASE2_ONLY", cursor.getString(0))
        }
        reopened.rawQuery("PRAGMA integrity_check", null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("ok", cursor.getString(0))
        }
        reopened.close()

        val wrongKey = ByteArray(32).also(SecureRandom()::nextBytes)
        var rejected = false
        try {
            val wrongDatabase = Phase2SqlCipherPoc.openExisting(file, wrongKey)
            try {
                wrongDatabase.rawQuery("SELECT marker FROM poc_records", null).use { cursor ->
                    cursor.moveToFirst()
                }
            } finally {
                wrongDatabase.close()
            }
        } catch (_: Exception) {
            rejected = true
        } finally {
            wrongKey.fill(0)
            dek.fill(0)
        }
        assertTrue("Wrong DEK must not open the encrypted database", rejected)
    }

    @Test
    fun androidKeystoreKeyIsAuthenticationBoundOrMissingCredentialFailsClosed() {
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        val manager = Phase2KeyManager(context)
        if (!keyguard.isDeviceSecure) {
            var rejected = false
            try {
                manager.createOrLoadAuthenticationBoundKey()
            } catch (_: IllegalStateException) {
                rejected = true
            }
            assertTrue("No secure screen lock must fail closed", rejected)
            return
        }

        val key = manager.createOrLoadAuthenticationBoundKey()
        assertTrue("Keystore key must require recent user authentication", manager.isAuthenticationBound(key))
    }


    @Test
    fun keystoreWrappingRequiresDeviceCredentialThenRoundTripsDek() {
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        org.junit.Assume.assumeTrue("Requires a configured secure device credential", keyguard.isDeviceSecure)
        val manager = Phase2KeyManager(context)
        manager.createOrLoadAuthenticationBoundKey()
        val dek = ByteArray(32).also(SecureRandom()::nextBytes)

        var rejectedBeforeAuthentication = false
        try {
            manager.wrapDek(dek)
        } catch (error: Exception) {
            var cause: Throwable? = error
            while (cause != null) {
                if (cause is UserNotAuthenticatedException) {
                    rejectedBeforeAuthentication = true
                    break
                }
                cause = cause.cause
            }
        }
        assertTrue("Keystore must reject wrapping before device authentication", rejectedBeforeAuthentication)

        val credentialIntent = keyguard.createConfirmDeviceCredentialIntent(
            "Finance App test",
            "Authenticate to verify the protected database key.",
        )
        assertNotNull("A device-credential confirmation intent is required", credentialIntent)
        context.startActivity(credentialIntent!!.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val automation = instrumentation.uiAutomation
        val deadline = SystemClock.elapsedRealtime() + 15_000L
        var credentialPromptVisible = false
        while (SystemClock.elapsedRealtime() < deadline) {
            val windowState = automation.executeShellCommand("dumpsys window").use { descriptor ->
                android.os.ParcelFileDescriptor.AutoCloseInputStream(descriptor).bufferedReader().use { it.readText() }
            }
            if (windowState.contains("ConfirmDeviceCredential", ignoreCase = true) ||
                windowState.contains("ConfirmLockPassword", ignoreCase = true)) {
                credentialPromptVisible = true
                break
            }
            SystemClock.sleep(250)
        }
        assertTrue("Device credential prompt must become visible", credentialPromptVisible)

        fun executeShell(command: String) {
            automation.executeShellCommand(command).use { descriptor ->
                android.os.ParcelFileDescriptor.AutoCloseInputStream(descriptor).bufferedReader().use { it.readText() }
            }
        }
        executeShell("input text 1234")
        executeShell("input keyevent 66")
        automation.waitForIdle(500, 10_000)
        SystemClock.sleep(500)

        val envelope = manager.wrapDek(dek)
        val recovered = manager.unwrapDek(envelope)
        assertArrayEquals("Authenticated unwrap must recover the original DEK", dek, recovered)
        dek.fill(0)
        recovered.fill(0)
    }

    @Test
    fun missingPreviouslyProvisionedKeystoreKeyIsNotSilentlyRegenerated() {
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        org.junit.Assume.assumeTrue("Requires a configured secure device credential", keyguard.isDeviceSecure)
        val manager = Phase2KeyManager(context)
        manager.createOrLoadAuthenticationBoundKey()
        manager.simulateMissingKeyForPoc()

        var rejected = false
        try {
            manager.createOrLoadAuthenticationBoundKey()
        } catch (_: IllegalStateException) {
            rejected = true
        }
        assertTrue("Missing provisioned key must fail closed, not regenerate", rejected)
    }

    @Test
    fun liteRtLmLoadsPinnedLocalModelAndRunsInferenceWithoutNetworkPermission() {
        val packageName = context.packageName
        val copyCommand = "run-as $packageName sh -c 'mkdir -p files/advisor_models && cp /data/local/tmp/finance-advisor-test.litertlm files/advisor_models/selected.litertlm' && echo MODEL_COPY_OK"
        val descriptor = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(copyCommand)
        val output = android.os.ParcelFileDescriptor.AutoCloseInputStream(descriptor).bufferedReader().use { it.readText() }
        assertTrue("Test model must be copied into private app storage: $output", output.contains("MODEL_COPY_OK"))
        val model = File(context.filesDir, "advisor_models/selected.litertlm")
        assertTrue("Model must be stored in app-private files", model.isFile)
        assertTrue("Pinned smoke-test model must be complete", model.length() > 300_000_000L)
        val bridge = AdvisorAiBridge(context)
        try {
            assertTrue("LiteRT-LM must initialise and pass its structured smoke test", bridge.validateImportedModel())
            val response = bridge.generateWithLiteRt("Return exactly one JSON object with intent unknown and an empty category.")
            assertTrue("LiteRT-LM must produce a non-empty local inference result", response.isNotBlank())
        } finally {
            bridge.close()
            model.delete()
        }
    }
    @Test
    fun disposablePlaintextMigrationCopiesDataAndRollbackLeavesSourceUntouched() {
        val directory = File(context.cacheDir, "phase2-sqlcipher-poc-migration").apply {
            deleteRecursively()
            mkdirs()
        }
        val sourceFile = File(directory, "synthetic-plaintext.db")
        val targetFile = File(directory, "synthetic-encrypted.db")
        val source = AndroidSQLiteDatabase.openOrCreateDatabase(sourceFile, null)
        source.execSQL("CREATE TABLE sample (id INTEGER PRIMARY KEY, marker TEXT NOT NULL)")
        source.execSQL("INSERT INTO sample(marker) VALUES ('SYNTHETIC_MIGRATION_ROW')")

        val dek = ByteArray(32).also(SecureRandom()::nextBytes)
        val target = SQLiteDatabase.openOrCreateDatabase(targetFile, dek, null, null, null)
        target.execSQL("CREATE TABLE sample (id INTEGER PRIMARY KEY, marker TEXT NOT NULL)")
        target.beginTransaction()
        try {
            source.rawQuery("SELECT id, marker FROM sample", null).use { cursor ->
                while (cursor.moveToNext()) {
                    target.execSQL(
                        "INSERT INTO sample(id, marker) VALUES (?, ?)",
                        arrayOf(cursor.getInt(0), cursor.getString(1)),
                    )
                }
            }
            target.setTransactionSuccessful()
        } finally {
            target.endTransaction()
        }
        target.close()

        val reopened = SQLiteDatabase.openOrCreateDatabase(targetFile, dek, null, null, null)
        reopened.rawQuery("SELECT marker FROM sample", null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("SYNTHETIC_MIGRATION_ROW", cursor.getString(0))
        }
        reopened.rawQuery("PRAGMA integrity_check", null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("ok", cursor.getString(0))
        }

        // An interrupted copy must roll back as a unit; source is never modified.
        reopened.beginTransaction()
        try {
            reopened.execSQL("INSERT INTO sample(marker) VALUES ('SHOULD_ROLL_BACK')")
        } finally {
            reopened.endTransaction()
        }
        reopened.rawQuery("SELECT COUNT(*) FROM sample", null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals(1, cursor.getInt(0))
        }
        source.rawQuery("SELECT COUNT(*) FROM sample", null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals(1, cursor.getInt(0))
        }
        reopened.close()
        source.close()
        dek.fill(0)
        directory.deleteRecursively()
    }
}
