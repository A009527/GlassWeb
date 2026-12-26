package com.glassweb.app.engine

import android.system.Os
import android.system.OsConstants
import java.io.File
import java.net.InetSocketAddress
import java.net.ServerSocket

object ProcUtils {
    /** Resolved once instead of doing reflective lookup on every start/stop. */
    private val pidMethod by lazy {
        try {
            Process::class.java.getMethod("pid")
        } catch (_: Exception) {
            null
        }
    }
    private val pidInToString = Regex("pid=(\\d+)")

    /**
     * Returns the PID of a started process. java.lang.Process.pid() is not exposed
     * by the Android compile classpath on every SDK, so reflection is used with a
     * fallback that parses Process.toString().
     */
    fun pidOf(process: Process): Int {
        try {
            val value = pidMethod?.invoke(process)
            when (value) {
                is Long -> return value.toInt()
                is Int -> return value
            }
        } catch (_: Exception) {
            // fall through to the string fallback
        }
        return pidInToString.find(process.toString())?.groupValues?.getOrNull(1)?.toIntOrNull() ?: -1
    }

    /**
     * Returns true when nothing is listening on [host]:[port] and we can bind it.
     *
     * SO_REUSEADDR is enabled like every real server we launch (nginx, php-fpm,
     * mariadbd, our FTP server): otherwise a connection left in TIME_WAIT after
     * stopping a service makes the port look busy for up to a minute and a
     * restart fails with "端口已被占用". An actively listening socket still
     * makes bind fail, so real conflicts are still detected.
     */
    fun isPortAvailable(port: Int, host: String = "127.0.0.1"): Boolean {
        if (port !in 1..65535) return false
        return try {
            ServerSocket().use { socket ->
                socket.reuseAddress = true
                socket.bind(InetSocketAddress(host, port))
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Parses the ppid (field 4) out of a /proc/<pid>/stat line. */
    fun parsePpid(stat: String): Int {
        val end = stat.lastIndexOf(')')
        if (end < 0 || end + 2 >= stat.length) return 0
        val rest = stat.substring(end + 2).split(' ')
        return rest.getOrNull(1)?.toIntOrNull() ?: 0
    }

    /** Parses utime + stime (clock ticks) out of a /proc/<pid>/stat line. */
    fun parseCpuTicks(stat: String): Long {
        val end = stat.lastIndexOf(')')
        if (end < 0 || end + 2 >= stat.length) return 0L
        val rest = stat.substring(end + 2).split(' ')
        val utime = rest.getOrNull(11)?.toLongOrNull() ?: 0L
        val stime = rest.getOrNull(12)?.toLongOrNull() ?: 0L
        return utime + stime
    }

    fun parseRssKb(status: String): Long {
        for (line in status.lineSequence()) {
            if (line.startsWith("VmRSS:")) {
                return line.substringAfter(':').trim().split(' ').firstOrNull()?.toLongOrNull() ?: 0L
            }
        }
        return 0L
    }

    private fun readProcFile(path: String): String? = try {
        File(path).readText()
    } catch (_: Exception) {
        null
    }

    fun cpuTicksOf(pid: Int): Long = readProcFile("/proc/$pid/stat")?.let(::parseCpuTicks) ?: 0L

    fun rssKbOf(pid: Int): Long = readProcFile("/proc/$pid/status")?.let(::parseRssKb) ?: 0L

    fun cmdlineOf(pid: Int): String =
        readProcFile("/proc/$pid/cmdline")?.replace('\u0000', ' ')?.trim() ?: ""

    private fun allPids(): List<Int> {
        val names = File("/proc").list() ?: return emptyList()
        return names.mapNotNull { it.toIntOrNull() }
    }

    /** Direct children of [pid] according to /proc. */
    fun childPids(pid: Int): List<Int> {
        val result = ArrayList<Int>()
        for (candidate in allPids()) {
            if (candidate == pid) continue
            val stat = readProcFile("/proc/$candidate/stat") ?: continue
            if (parsePpid(stat) == pid) result.add(candidate)
        }
        return result
    }

    /** All descendants of [pid], deepest-first so children die before their parent. */
    fun descendants(pid: Int): List<Int> {
        val ordered = ArrayList<Int>()
        fun visit(p: Int, depth: Int) {
            if (depth > 16) return
            for (child in childPids(p)) {
                visit(child, depth + 1)
                ordered.add(child)
            }
        }
        visit(pid, 0)
        return ordered
    }

    private fun signal(pid: Int, signal: Int) {
        try {
            Os.kill(pid, signal)
        } catch (_: Exception) {
            // The process may already be gone.
        }
    }

    /** Sends [signal] to every descendant of [pid] and then to [pid] itself. */
    fun killTree(pid: Int, signal: Int = OsConstants.SIGTERM) {
        for (child in descendants(pid)) signal(child, signal)
        signal(pid, signal)
    }

    /**
     * SIGKILLs processes left over from a previous app run. A process matches when its
     * command line contains [marker] or any of [extraMarkers] (daemons such as nginx and
     * php-fpm rewrite their process title, so workers no longer carry the app path).
     * The whole process tree is killed: killing only the master would leave workers alive
     * still holding the inherited listening socket, which keeps the port "occupied".
     */
    fun killOrphans(marker: String, excludePids: Set<Int>, extraMarkers: List<String> = emptyList()): Int {
        var killed = 0
        val selfPid = android.os.Process.myPid()
        val seen = HashSet<Int>()
        for (pid in allPids()) {
            if (pid == selfPid || pid in excludePids) continue
            val cmd = cmdlineOf(pid)
            if (cmd.isEmpty()) continue
            val matched = cmd.contains(marker) || extraMarkers.any { it.isNotEmpty() && cmd.contains(it) }
            if (!matched) continue
            val tree = ArrayList<Int>()
            tree.addAll(descendants(pid))
            tree.add(pid)
            for (target in tree) {
                if (target == selfPid || target in excludePids || !seen.add(target)) continue
                signal(target, OsConstants.SIGKILL)
                killed++
            }
        }
        return killed
    }
}
