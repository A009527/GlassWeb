package com.glassweb.app.engine

import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.Paths
import java.util.zip.GZIPInputStream
import java.util.zip.ZipInputStream

/**
 * Minimal extraction support for the archive formats used by rootfs packages:
 * .zip, .tar, .tar.gz / .tgz. Everything is written through [PathGuard] so a
 * malicious archive cannot escape the destination directory.
 */
object ArchiveExtractor {
    fun extract(archive: File, destDir: File) {
        destDir.mkdirs()
        val lower = archive.name.lowercase()
        when {
            lower.endsWith(".zip") ->
                ZipInputStream(BufferedInputStream(FileInputStream(archive))).use { extractZip(it, destDir) }

            lower.endsWith(".tar.gz") || lower.endsWith(".tgz") ->
                GZIPInputStream(BufferedInputStream(FileInputStream(archive))).use { extractTar(it, destDir) }

            lower.endsWith(".tar") ->
                BufferedInputStream(FileInputStream(archive)).use { extractTar(it, destDir) }

            else -> throw IOException("不支持的归档格式: ${archive.name}")
        }
    }

    private fun extractZip(input: ZipInputStream, dest: File) {
        var entry = input.nextEntry
        while (entry != null) {
            val target = PathGuard.resolve(dest, entry.name)
            if (entry.isDirectory) {
                target.mkdirs()
            } else {
                target.parentFile?.mkdirs()
                FileOutputStream(target).use { out -> input.copyTo(out, 64 * 1024) }
                if (isExecutablePath(entry.name)) target.setExecutable(true, false)
            }
            entry = input.nextEntry
        }
    }

    private fun readFully(input: InputStream, buffer: ByteArray): Int {
        var offset = 0
        while (offset < buffer.size) {
            val read = input.read(buffer, offset, buffer.size - offset)
            if (read < 0) break
            offset += read
        }
        return offset
    }

    private fun skipFully(input: InputStream, count: Long) {
        var remaining = count
        val scratch = ByteArray(8 * 1024)
        while (remaining > 0) {
            val read = input.read(scratch, 0, minOf(scratch.size.toLong(), remaining).toInt())
            if (read < 0) break
            remaining -= read
        }
    }

    private fun cString(buffer: ByteArray, offset: Int, length: Int): String {
        var end = offset
        val limit = minOf(offset + length, buffer.size)
        while (end < limit && buffer[end] != 0.toByte()) end++
        return String(buffer, offset, end - offset, Charsets.UTF_8)
    }

    /** Extracts "path=..." from a PAX extended header payload, if present. */
    fun parsePaxPath(data: ByteArray): String? {
        val text = String(data, Charsets.UTF_8)
        var pos = 0
        var path: String? = null
        while (pos < text.length) {
            val space = text.indexOf(' ', pos)
            if (space < 0) break
            val length = text.substring(pos, space).toIntOrNull() ?: break
            if (length <= 0) break
            val record = text.substring(space + 1, minOf(text.length, pos + length)).trimEnd('\n')
            val eq = record.indexOf('=')
            if (eq > 0 && record.substring(0, eq) == "path") {
                path = record.substring(eq + 1)
            }
            pos += length
        }
        return path
    }

    private fun extractTar(input: InputStream, dest: File) {
        val header = ByteArray(512)
        var longName: String? = null
        var paxPath: String? = null

        while (true) {
            val read = readFully(input, header)
            if (read == 0) break
            if (read < 512) throw IOException("tar 头部不完整")
            if (header.all { it == 0.toByte() }) break

            val rawName = cString(header, 0, 100)
            val mode = cString(header, 100, 8).trim().toIntOrNull(8) ?: 0
            val size = cString(header, 124, 12).trim().toIntOrNull(8) ?: 0
            val type = header[156].toInt().toChar()
            val linkName = cString(header, 157, 100)
            val prefix = cString(header, 345, 155)
            val name = if (prefix.isNotEmpty()) "$prefix/$rawName" else rawName

            val payload = if (size > 0) {
                val data = ByteArray(size)
                var offset = 0
                while (offset < size) {
                    val n = input.read(data, offset, size - offset)
                    if (n < 0) break
                    offset += n
                }
                skipFully(input, ((512 - size % 512) % 512).toLong())
                data
            } else {
                ByteArray(0)
            }

            when (type) {
                'L' -> {
                    longName = String(payload, Charsets.UTF_8).trimEnd('\u0000')
                    continue
                }

                'x' -> {
                    paxPath = parsePaxPath(payload) ?: paxPath
                    continue
                }

                'g', 'K' -> continue
            }

            val effectiveName = paxPath ?: longName ?: name
            if (effectiveName.isEmpty()) continue
            val target = PathGuard.resolve(dest, effectiveName)

            when {
                type == '5' || effectiveName.endsWith("/") -> {
                    target.mkdirs()
                }

                type == '2' -> {
                    target.parentFile?.mkdirs()
                    try {
                        Files.deleteIfExists(target.toPath())
                        Files.createSymbolicLink(target.toPath(), Paths.get(linkName))
                    } catch (_: Exception) {
                        // Symlinks are optional for the runtime; ignore failures.
                    }
                }

                type == '1' -> {
                    val source = try {
                        PathGuard.resolve(dest, linkName)
                    } catch (_: SecurityException) {
                        null
                    }
                    if (source != null && source.isFile) {
                        target.parentFile?.mkdirs()
                        source.copyTo(target, overwrite = true)
                        if (isExecutablePath(effectiveName)) target.setExecutable(true, false)
                    }
                }

                type == '0' || type == '\u0000' || type == '7' -> {
                    target.parentFile?.mkdirs()
                    FileOutputStream(target).use { it.write(payload) }
                    if (mode and 0b001_001_001 != 0 || isExecutablePath(effectiveName)) {
                        target.setExecutable(true, false)
                    }
                }
            }
            // Reset per-entry metadata once it has been consumed.
            longName = null
            paxPath = null
        }
    }

    private fun isExecutablePath(path: String): Boolean {
        val normalized = path.replace('\\', '/').trimStart('/')
        val parts = normalized.split('/')
        return parts.any { it == "bin" || it == "sbin" } || normalized.endsWith(".sh")
    }
}
