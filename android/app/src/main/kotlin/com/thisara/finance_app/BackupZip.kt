package com.thisara.finance_app

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.io.PushbackInputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** One file holding the records as text and the bill photos beside it. */
object BackupZip {
    private const val RECORDS = "backup.json"
    private const val BILLS = "bills/"
    private const val MAX_TEXT = 20L * 1024 * 1024
    private const val MAX_PHOTO = 15L * 1024 * 1024
    private const val MAX_ALL = 500L * 1024 * 1024

    /** Only plain file names, so nothing can be written outside the folder. */
    private fun safe(name: String) =
        Regex("[A-Za-z0-9._-]{1,128}").matches(name) && !name.contains("..") && name != "."

    /** Returns how many photos were written. */
    fun write(out: OutputStream, text: String, billDir: File, bills: List<String>): Int {
        var photos = 0
        val zip = ZipOutputStream(out)
        zip.putNextEntry(ZipEntry(RECORDS))
        zip.write(text.toByteArray())
        zip.closeEntry()
        for (name in bills.distinct()) {
            val file = File(billDir, name)
            if (!safe(name) || !file.isFile) continue
            zip.putNextEntry(ZipEntry(BILLS + name))
            file.inputStream().use { it.copyTo(zip) }
            zip.closeEntry()
            photos++
        }
        zip.finish()
        return photos
    }

    fun bytes(input: InputStream, limit: Long): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(65536)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) return out.toByteArray()
            check(out.size() + count <= limit) { "The file is too large" }
            out.write(buffer, 0, count)
        }
    }

    /** The records text. Photos are put in [photoDir]. A text file still works. */
    fun read(input: InputStream, photoDir: File): String {
        photoDir.deleteRecursively()
        val peek = PushbackInputStream(input, 2)
        val first = peek.read()
        val second = peek.read()
        if (second >= 0) peek.unread(second)
        if (first >= 0) peek.unread(first)
        if (first != 'P'.code || second != 'K'.code) {
            return bytes(peek, MAX_TEXT).toString(Charsets.UTF_8)
        }
        photoDir.mkdirs()
        var text: String? = null
        var total = 0L
        val zip = ZipInputStream(peek)
        while (true) {
            val entry = zip.nextEntry ?: break
            if (entry.name == RECORDS) {
                text = bytes(zip, MAX_TEXT).toString(Charsets.UTF_8)
            } else if (entry.name.startsWith(BILLS)) {
                val name = entry.name.removePrefix(BILLS)
                if (!safe(name)) continue
                val photo = bytes(zip, MAX_PHOTO)
                total += photo.size
                check(total <= MAX_ALL) { "The backup is too large" }
                File(photoDir, name).writeBytes(photo)
            }
        }
        return text ?: throw IllegalStateException("This zip file is not a backup")
    }
}
