package com.glassweb.app.engine

import java.io.File
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** Runs a single shell command inside the rootfs environment (no root access). */
class TerminalRunner(
    private val paths: EnginePaths,
    private val settings: SettingsStore,
) {
    private val current = AtomicReference<Process?>(null)

    fun run(command: String, timeoutSeconds: Long = 30): Map<String, Any?> {
        val trimmed = command.trim()
        if (trimmed.isEmpty()) {
            return mapOf("stdout" to "", "stderr" to "", "exitCode" to 0, "timedOut" to false)
        }
        if (!paths.rootfsDir.isDirectory) {
            return mapOf(
                "stdout" to "",
                "stderr" to "rootfs 尚未安装",
                "exitCode" to 127,
                "timedOut" to false,
            )
        }
        // BusyBox sh symlink (files/tools/sh) first, then legacy rootfs shells, then system sh.
        val args = RuntimeEnv.shellCommand(paths) + listOf("-c", trimmed)

        val pb = ProcessBuilder(args)
        pb.directory(paths.sitesDir)
        pb.redirectErrorStream(false)
        val env = pb.environment()
        env.putAll(RuntimeEnv.build(paths, settings))
        val proc = pb.start()
        current.set(proc)

        val out = StringBuilder()
        val err = StringBuilder()
        val maxChars = 200_000

        val outReader = Thread {
            try {
                proc.inputStream.bufferedReader().use { reader ->
                    while (true) {
                        val line = reader.readLine() ?: break
                        synchronized(out) {
                            if (out.length < maxChars) {
                                out.append(line).append('\n')
                            }
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }.apply { isDaemon = true; start() }

        val errReader = Thread {
            try {
                proc.errorStream.bufferedReader().use { reader ->
                    while (true) {
                        val line = reader.readLine() ?: break
                        synchronized(err) {
                            if (err.length < maxChars) {
                                err.append(line).append('\n')
                            }
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }.apply { isDaemon = true; start() }

        val finished = try {
            proc.waitFor(timeoutSeconds, TimeUnit.SECONDS)
        } catch (_: InterruptedException) {
            false
        }
        val timedOut = !finished
        if (timedOut) {
            ProcUtils.killTree(ProcUtils.pidOf(proc), android.system.OsConstants.SIGKILL)
            proc.destroyForcibly()
        }
        try {
            outReader.join(500)
            errReader.join(500)
        } catch (_: InterruptedException) {
        }
        current.compareAndSet(proc, null)
        return mapOf(
            "stdout" to out.toString(),
            "stderr" to err.toString(),
            "exitCode" to if (timedOut) -1 else proc.exitValue(),
            "timedOut" to timedOut,
        )
    }

    fun cancel() {
        val proc = current.getAndSet(null) ?: return
        ProcUtils.killTree(ProcUtils.pidOf(proc), android.system.OsConstants.SIGKILL)
        proc.destroyForcibly()
    }
}
