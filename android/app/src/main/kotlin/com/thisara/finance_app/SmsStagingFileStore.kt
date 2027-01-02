package com.thisara.finance_app

import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/**
 * Atomic, idempotent storage for encrypted SMS envelopes and non-sensitive
 * completion tombstones. Temporary files are never staged candidates.
 */
internal object SmsStagingFileStore {
    private val idPattern = Regex("[a-f0-9]{32}")
    private const val TEMP_SUFFIX = ".tmp"
    private const val ENVELOPE_SUFFIX = ".smsx"
    private const val COMPLETE_SUFFIX = ".done"
    private const val STALE_TEMP_AGE_MS = 60L * 60L * 1000L
    private const val COMPLETION_RETENTION_MS = 11L * 24L * 60L * 60L * 1000L

    fun cleanupStaleTemporaryFiles(directory: File, nowMillis: Long) {
        synchronized(SmsStagingStorageLock.lock) {
            directory.listFiles()?.filter { file ->
                file.isFile && file.name.endsWith(TEMP_SUFFIX) &&
                    nowMillis - file.lastModified() > STALE_TEMP_AGE_MS
            }?.forEach { it.delete() }
        }
    }

    /** Drop tombstones only after the worker's ten-day SMS query window expires. */
    fun cleanupExpiredCompletionMarkers(directory: File, nowMillis: Long) {
        synchronized(SmsStagingStorageLock.lock) {
            directory.listFiles()?.filter { file ->
                file.isFile && file.name.endsWith(COMPLETE_SUFFIX) &&
                    nowMillis - file.lastModified() > COMPLETION_RETENTION_MS
            }?.forEach { marker ->
                val id = marker.name.removeSuffix(COMPLETE_SUFFIX)
                val envelope = File(directory, "$id$ENVELOPE_SUFFIX")
                val envelopeRemoved = !envelope.exists() || envelope.delete()
                if (envelopeRemoved) marker.delete()
            }
        }
    }

    fun isCompleted(directory: File, id: String): Boolean {
        if (!idPattern.matches(id)) return false
        synchronized(SmsStagingStorageLock.lock) {
            return File(directory, "$id$COMPLETE_SUFFIX").exists()
        }
    }

    /**
     * Returns false when opt-in is revoked or the SMS was already completed.
     * Existing IDs are left untouched, making concurrent retries idempotent.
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
                if (!shouldPublish() || File(directory, "$id$COMPLETE_SUFFIX").exists()) return false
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

    fun envelopes(directory: File): List<File> = synchronized(SmsStagingStorageLock.lock) {
        directory.listFiles()
            ?.filter { file ->
                file.isFile && file.name.endsWith(ENVELOPE_SUFFIX) &&
                    !File(directory, file.name.removeSuffix(ENVELOPE_SUFFIX) + COMPLETE_SUFFIX).exists()
            }
            ?.sortedBy { it.name }
            ?: emptyList()
    }

    /**
     * Persist a hash-only completion marker before deleting its envelope.
     * A failed marker write leaves the encrypted envelope available for retry.
     */
    fun completeIds(directory: File, ids: Iterable<String>) {
        if (!directory.exists() && !directory.mkdirs()) {
            throw IOException("Could not create SMS staging directory.")
        }
        synchronized(SmsStagingStorageLock.lock) {
            ids.filter(idPattern::matches).forEach { id ->
                val marker = File(directory, "$id$COMPLETE_SUFFIX")
                if (!marker.exists()) {
                    val temporary = File.createTempFile("$id-", TEMP_SUFFIX, directory)
                    try {
                        FileOutputStream(temporary).use { stream ->
                            stream.write(byteArrayOf(1))
                            stream.fd.sync()
                        }
                        if (!temporary.renameTo(marker) && !marker.exists()) {
                            throw IOException("Could not publish SMS completion marker.")
                        }
                    } finally {
                        if (temporary.exists()) temporary.delete()
                    }
                }
                val envelope = File(directory, "$id$ENVELOPE_SUFFIX")
                if (!envelope.delete() && envelope.exists()) {
                    throw IOException("Could not remove completed SMS envelope.")
                }
            }
        }
    }

    fun clear(directory: File) {
        synchronized(SmsStagingStorageLock.lock) {
            val remaining = directory.listFiles()?.filter {
                it.isFile && (it.name.endsWith(ENVELOPE_SUFFIX) ||
                    it.name.endsWith(TEMP_SUFFIX) || it.name.endsWith(COMPLETE_SUFFIX))
            }?.filter { file -> !file.delete() && file.exists() }.orEmpty()
            if (remaining.isNotEmpty()) {
                throw IOException("Could not clear all encrypted SMS staging files.")
            }
        }
    }
}
