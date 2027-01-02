package com.thisara.finance_app

import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsStagingFileStoreTest {
    private fun id(char: Char = 'a') = char.toString().repeat(32)

    @Test fun publishesOnlyCompleteEncryptedEnvelopeAndIsIdempotent() {
        val directory = Files.createTempDirectory("sms-staging").toFile()
        try {
            val first = byteArrayOf(1, 2, 3, 4)
            assertTrue(SmsStagingFileStore.write(directory, id(), first) { true })
            assertArrayEquals(first, SmsStagingFileStore.envelopes(directory).single().readBytes())

            // A retry for the same SMS ID must not replace an existing envelope.
            assertTrue(SmsStagingFileStore.write(directory, id(), byteArrayOf(9, 9)) { true })
            assertArrayEquals(first, SmsStagingFileStore.envelopes(directory).single().readBytes())
            assertTrue(directory.listFiles()!!.none { it.name.endsWith(".tmp") })
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test fun optOutBeforeAtomicPublicationLeavesNoEnvelope() {
        val directory = Files.createTempDirectory("sms-staging").toFile()
        try {
            assertFalse(SmsStagingFileStore.write(directory, id(), byteArrayOf(1, 2, 3)) { false })
            assertTrue(SmsStagingFileStore.envelopes(directory).isEmpty())
            assertTrue(directory.listFiles()!!.none { it.name.endsWith(".tmp") })
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test fun interruptedTemporaryWritesAreIgnoredAndOnlyStaleFilesAreRemoved() {
        val directory = Files.createTempDirectory("sms-staging").toFile()
        try {
            val stale = directory.resolve("stale.tmp").apply {
                writeBytes(byteArrayOf(1))
                setLastModified(System.currentTimeMillis() - 2 * 60 * 60 * 1000L)
            }
            val recent = directory.resolve("active.tmp").apply { writeBytes(byteArrayOf(2)) }
            val candidate = directory.resolve(id() + ".smsx").apply { writeBytes(byteArrayOf(3)) }

            assertEquals(listOf(candidate), SmsStagingFileStore.envelopes(directory))
            SmsStagingFileStore.cleanupStaleTemporaryFiles(directory, System.currentTimeMillis())

            assertFalse(stale.exists())
            assertTrue(recent.exists())
            assertTrue(candidate.exists())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test fun completionMarkerPreventsAProcessedSmsFromBeingRestaged() {
        val directory = Files.createTempDirectory("sms-staging").toFile()
        try {
            assertTrue(SmsStagingFileStore.write(directory, id(), byteArrayOf(1, 2, 3)) { true })
            SmsStagingFileStore.completeIds(directory, listOf(id()))

            assertTrue(SmsStagingFileStore.isCompleted(directory, id()))
            assertTrue(SmsStagingFileStore.envelopes(directory).isEmpty())
            assertFalse(SmsStagingFileStore.write(directory, id(), byteArrayOf(9, 9)) { true })
            assertTrue(SmsStagingFileStore.envelopes(directory).isEmpty())
        } finally {
            directory.deleteRecursively()
        }
    }


    @Test fun expiredCompletionMarkerRemovesAnyOrphanedEnvelopeBeforeMarker() {
        val directory = Files.createTempDirectory("sms-staging").toFile()
        try {
            val marker = directory.resolve(id() + ".done").apply {
                writeBytes(byteArrayOf(1))
                setLastModified(System.currentTimeMillis() - 12L * 24 * 60 * 60 * 1000)
            }
            val envelope = directory.resolve(id() + ".smsx").apply { writeBytes(byteArrayOf(2)) }

            SmsStagingFileStore.cleanupExpiredCompletionMarkers(directory, System.currentTimeMillis())

            assertFalse(envelope.exists())
            assertFalse(marker.exists())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test fun completionAndClearOnlyRemoveExpectedStagingFiles() {
        val directory = Files.createTempDirectory("sms-staging").toFile()
        try {
            directory.resolve(id() + ".smsx").writeBytes(byteArrayOf(1))
            directory.resolve(id('b') + ".smsx").writeBytes(byteArrayOf(2))
            directory.resolve("other.tmp").writeBytes(byteArrayOf(3))
            directory.resolve("keep.txt").writeText("synthetic")

            SmsStagingFileStore.completeIds(directory, listOf(id(), "../keep"))
            assertFalse(directory.resolve(id() + ".smsx").exists())
            assertTrue(directory.resolve(id('b') + ".smsx").exists())
            assertTrue(SmsStagingFileStore.isCompleted(directory, id()))
            assertTrue(directory.resolve("keep.txt").exists())

            SmsStagingFileStore.clear(directory)
            assertFalse(directory.resolve(id('b') + ".smsx").exists())
            assertFalse(directory.resolve("other.tmp").exists())
            // User opt-out removes message copies but retains short-lived hash-only
            // markers so re-enabling the scan does not re-stage recently reviewed SMS.
            assertTrue(directory.resolve(id() + ".done").exists())
            assertTrue(SmsStagingFileStore.isCompleted(directory, id()))
            assertTrue(directory.resolve("keep.txt").exists())
        } finally {
            directory.deleteRecursively()
        }
    }
}
