package com.thisara.finance_app

import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/**
 * Atomic, idempotent storage for already-encrypted SMS envelopes.
 * Temporary files are never returned as staged candidates.
 */
internal object SmsStagingFileStore {
    private val idPattern = Regex("[a-f0-9]{32}")
    private const val TEMP_SUFFIX = ".tmp"
    private const val ENVELOPE_SUFFIX = ".smsx"
    private const val STALE_TEMP_AGE_MS = 60L * 60L * 1000L

    fun cleanupStaleTemporaryFiles(directory: File, nowMillis: Long) {
        synchronized(SmsStagingStorageLock.lock) {
            directory.listFiles()?.filter { file ->
                file.isFile && file.name.endsWith(TEMP_SUFFIX) &&
                    nowMillis - file.lastModified() > STALE_TEMP_AGE_MS
            }?.forEach { it.delete() }
        }
    }

    /**
     * Returns false when opt-in is revoked before publication. Existing IDs
     * are left untouched, making retries idempotent.
     */
    fun write(
        directory: File,
        id: String,
        encryptedEnvelope: ByteArray,
        shouldPublish: () -> Boolean,
    ): Boolean {
        require(idPattern.matches(id)) { "Invalid staged SMS identifier." }
        if (!directory.exists() && !directory.mkdirs()) {
            throw IOException("Could not create SMS staging directory.")
        }
        val target = File(directory, "$id$ENVELOPE_SUFFIX")
        if (target.exists()) return true

        val temporary = File.createTempFile("$id-", TEMP_SUFFIX, directory)
        try {
            FileOutputStream(temporary).use { stream ->
                stream.write(encryptedEnvelope)
                stream.fd.sync()
            }
            synchronized(SmsStagingStorageLock.lock) {
                if (!shouldPublish()) return false
                if (target.exists()) return true
                if (!temporary.renameTo(target)) {
                    if (target.exists()) return true
                    throw IOException("Could not publish encrypted SMS envelope.")
                }
            }
            return true
        } finally {
            if (temporary.exists()) temporary.delete()
        }
    }

    fun envelopes(directory: File): List<File> =
        directory.listFiles()
            ?.filter { it.isFile && it.name.endsWith(ENVELOPE_SUFFIX) }
            ?.sortedBy { it.name }
            ?: emptyList()

    fun deleteIds(directory: File, ids: Iterable<String>) {
        synchronized(SmsStagingStorageLock.lock) {
            ids.filter(idPattern::matches).forEach { File(directory, "$it$ENVELOPE_SUFFIX").delete() }
        }
    }

    fun clear(directory: File) {
        synchronized(SmsStagingStorageLock.lock) {
            directory.listFiles()?.filter {
                it.isFile && (it.name.endsWith(ENVELOPE_SUFFIX) || it.name.endsWith(TEMP_SUFFIX))
            }?.forEach { it.delete() }
        }
    }
}
