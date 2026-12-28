package com.thisara.finance_app.phase2

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileOutputStream
import java.security.SecureRandom

/**
 * Debug-only manual test surface. It is excluded from release builds.
 * Launch with: adb shell am start -a com.thisara.finance_app.PHASE2_POC
 */
class Phase2PocActivity : Activity() {
    private lateinit var status: TextView
    private val requestCode = 9201
    private val envelopeFile by lazy { File(filesDir, "phase2-poc/dek-envelope.bin") }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        status = TextView(this).apply {
            textSize = 16f
            text = "Disposable Phase 2 test only. No production database is opened."
            setPadding(32, 32, 32, 32)
        }
        val run = Button(this).apply {
            text = "Authenticate and test Keystore key"
            setOnClickListener { requestDeviceAuthentication() }
        }
        val simulateLoss = Button(this).apply {
            text = "Simulate missing Keystore key (failure test)"
            setOnClickListener {
                Phase2KeyManager(this@Phase2PocActivity).simulateMissingKeyForPoc()
                status.text = "POC key alias removed but provisioned marker retained. Authenticate to verify no replacement is generated."
            }
        }
        val clear = Button(this).apply {
            text = "Reset POC envelope and POC key"
            setOnClickListener {
                envelopeFile.delete()
                Phase2KeyManager(this@Phase2PocActivity).deletePocKey()
                status.text = "POC-only envelope and key explicitly reset."
            }
        }
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(status)
            addView(run)
            addView(simulateLoss)
            addView(clear)
        })
    }

    private fun requestDeviceAuthentication() {
        try {
            Phase2KeyManager(this).requireSecureDeviceCredential()
            val manager = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
            @Suppress("DEPRECATION")
            val intent = manager.createConfirmDeviceCredentialIntent(
                "Phase 2 encryption test",
                "Authenticate to use the disposable database key",
            )
            if (intent == null) {
                status.text = "BLOCKED: device credential prompt unavailable. No key use permitted."
                return
            }
            startActivityForResult(intent, requestCode)
        } catch (error: Exception) {
            status.text = "BLOCKED: secure device credential is required. No key was regenerated."
        }
    }

    @Deprecated("Uses the device credential confirmation activity for this isolated POC.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != this.requestCode) return
        if (resultCode != RESULT_OK) {
            status.text = "Authentication was not completed. Key use remains blocked."
            return
        }
        try {
            val manager = Phase2KeyManager(this)
            val dek = if (envelopeFile.exists()) {
                manager.unwrapDek(readEnvelope())
            } else {
                ByteArray(32).also(SecureRandom()::nextBytes).also { generated ->
                    writeEnvelope(manager.wrapDek(generated))
                }
            }
            val recovered = manager.unwrapDek(readEnvelope())
            check(dek.contentEquals(recovered)) { "DEK verification failed" }
            dek.fill(0)
            recovered.fill(0)
            status.text = "PASS: authenticated Keystore wrap/unwrap succeeded. POC only."
        } catch (error: Exception) {
            status.text = if (Phase2KeyManager(this).isInvalidated(error)) {
                "BLOCKED: Keystore key is invalidated. No replacement key was generated."
            } else {
                "BLOCKED: Keystore operation failed or authentication expired. No fallback used."
            }
        }
    }

    private fun writeEnvelope(envelope: Phase2KeyManager.Envelope) {
        envelopeFile.parentFile?.mkdirs()
        val temporary = File(envelopeFile.parentFile, "dek-envelope.tmp")
        FileOutputStream(temporary).use { stream ->
            DataOutputStream(stream).use { output ->
                output.writeInt(envelope.version)
                output.writeInt(envelope.iv.size)
                output.write(envelope.iv)
                output.writeInt(envelope.ciphertext.size)
                output.write(envelope.ciphertext)
                output.flush()
                stream.fd.sync()
            }
        }
        check(temporary.renameTo(envelopeFile)) { "Could not persist POC envelope atomically" }
    }

    private fun readEnvelope(): Phase2KeyManager.Envelope =
        DataInputStream(envelopeFile.inputStream()).use { input ->
            val version = input.readInt()
            val ivSize = input.readInt()
            require(version == 1 && ivSize == 12)
            val iv = ByteArray(ivSize).also(input::readFully)
            val cipherSize = input.readInt()
            require(cipherSize in 16..128)
            val ciphertext = ByteArray(cipherSize).also(input::readFully)
            require(input.read() == -1) { "Unexpected trailing envelope data" }
            Phase2KeyManager.Envelope(version, iv, ciphertext)
        }
}
