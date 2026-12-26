package com.glassweb.app.engine

import java.io.File
import java.io.IOException

/**
 * Collects log lines per service: a bounded in-memory ring buffer for the UI,
 * a rotating file on disk, and a listener used to push lines to Flutter.
 */
class LogBus(private val logsDir: File) {
    private val lock = Any()
    private val fileLock = Any()
    private val buffers = HashMap<String, ArrayDeque<String>>()
    /** Reused per-service log files (the path never changes, even across rotation). */
    private val logFiles = HashMap<String, File>()

    /** Invoked from arbitrary threads with (serviceId, line, timestampMs). */
    @Volatile
    var listener: ((String, String, Long) -> Unit)? = null

    fun append(serviceId: String, rawLine: String) {
        val line = rawLine.take(MAX_LINE_LENGTH)
        val ts = System.currentTimeMillis()
        synchronized(lock) {
            val buffer = buffers.getOrPut(serviceId) { ArrayDeque() }
            buffer.addLast(line)
            while (buffer.size > MAX_LINES) buffer.removeFirst()
        }
        appendToFile(serviceId, line)
        listener?.invoke(serviceId, line, ts)
    }

    fun lines(serviceId: String, limit: Int = 200): List<String> {
        synchronized(lock) {
            return buffers[serviceId]?.toList()?.takeLast(limit.coerceIn(1, MAX_LINES)) ?: emptyList()
        }
    }

    fun clear(serviceId: String) {
        synchronized(lock) { buffers.remove(serviceId) }
        synchronized(fileLock) {
            try {
                logsDir.mkdirs()
                File(logsDir, "service-$serviceId.log").delete()
            } catch (_: IOException) {
            }
        }
    }

    private fun appendToFile(serviceId: String, line: String) {
        synchronized(fileLock) {
            try {
                // Check once instead of calling mkdirs() (a syscall) for every log line.
                if (!logsDir.isDirectory) logsDir.mkdirs()
                val file = logFiles.getOrPut(serviceId) { File(logsDir, "service-$serviceId.log") }
                if (file.length() > MAX_FILE_BYTES) {
                    val rotated = File(logsDir, "service-$serviceId.log.1")
                    rotated.delete()
                    file.renameTo(rotated)
                }
                file.appendText(line + "\n")
            } catch (_: IOException) {
                // Logging must never crash the engine.
            }
        }
    }

    companion object {
        private const val MAX_LINES = 600
        private const val MAX_LINE_LENGTH = 2000
        private const val MAX_FILE_BYTES = 1024 * 1024L
    }
}
