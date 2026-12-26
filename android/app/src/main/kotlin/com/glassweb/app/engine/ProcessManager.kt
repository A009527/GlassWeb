package com.glassweb.app.engine

import android.content.Context
import android.system.OsConstants
import java.io.File
import java.util.concurrent.TimeUnit

/**
 * Starts, stops and supervises the three local services. Every process runs as the
 * app's own uid from the app-private rootfs directory; no root is ever requested.
 */
class ProcessManager(
    private val context: Context,
    private val paths: EnginePaths,
    private val settings: SettingsStore,
    private val logBus: LogBus,
    private val rootfs: RootfsManager,
    private val ftpServer: FtpServer = FtpServer(),
) {
    private class Runtime(val id: ServiceId) {
        var state: ServiceState = ServiceState.STOPPED
        var process: Process? = null
        var pid: Int? = null
        var lastError: String? = null

        /** True for services served in-process by the engine (FTP) instead of a child process. */
        var externalRunning: Boolean = false
    }

    private val lock = Any()
    private val runtimes: Map<ServiceId, Runtime> = linkedMapOf(
        ServiceId.MYSQL to Runtime(ServiceId.MYSQL),
        ServiceId.PHP to Runtime(ServiceId.PHP),
        ServiceId.FTP to Runtime(ServiceId.FTP),
        ServiceId.APACHE to Runtime(ServiceId.APACHE),
        ServiceId.NGINX to Runtime(ServiceId.NGINX),
    )

    /** State change notifications are dispatched on the calling thread. */
    @Volatile
    var onStateChanged: ((ServiceSnapshot) -> Unit)? = null

    /** Invoked whenever the number of running services changes. */
    @Volatile
    var onActivityChanged: ((Int) -> Unit)? = null

    init {
        rootfs.runningChecker = { runningCount() > 0 }
    }

    // -------------------------------------------------------------- queries

    private fun portOf(id: ServiceId): Int = when (id) {
        ServiceId.NGINX -> settings.nginxPort
        ServiceId.APACHE -> settings.apachePort
        ServiceId.FTP -> settings.ftpPort
        ServiceId.PHP -> settings.phpPort
        ServiceId.MYSQL -> settings.mysqlPort
    }

    /**
     * jniLibs first (Android 10+ only allows executing from nativeLibraryDir), then the
     * legacy rootfs/bin layout used by the targetSdk 28 compatibility build.
     */
    private fun binaryOf(id: ServiceId): File? = when (id) {
        ServiceId.NGINX -> RuntimeEnv.resolveExecutable(paths, "libnginx.so", "bin/nginx")
        ServiceId.APACHE -> RuntimeEnv.resolveExecutable(paths, "libhttpd.so", "bin/httpd")
        ServiceId.FTP -> null
        ServiceId.PHP -> RuntimeEnv.resolveExecutable(paths, "libphp-fpm.so", "bin/php-fpm", "sbin/php-fpm")
        ServiceId.MYSQL -> RuntimeEnv.resolveExecutable(paths, "libmariadbd.so", "bin/mariadbd", "bin/mysqld")
    }

    private fun argsOf(id: ServiceId): List<String> = when (id) {
        ServiceId.NGINX -> listOf(
            "-p", paths.rootfsDir.absolutePath,
            "-c", paths.nginxConfFile().absolutePath,
            // -e overrides the compile-time default error_log (a Termux $PREFIX path).
            "-e", File(paths.logsDir, "nginx-error.log").absolutePath,
            "-g", "daemon off;",
        )

        ServiceId.APACHE -> listOf(
            "-d", paths.rootfsDir.absolutePath,
            "-f", paths.apacheConfFile().absolutePath,
            "-DFOREGROUND",
        )

        ServiceId.FTP -> emptyList()

        ServiceId.PHP -> listOf(
            "-y", paths.phpFpmConfFile().absolutePath,
            "-c", paths.phpIniFile().absolutePath,
            "-F",
        )

        ServiceId.MYSQL -> listOf(
            "--defaults-file=${paths.myCnfFile().absolutePath}",
            "--console",
        )
    }

    private fun snapshot(rt: Runtime): ServiceSnapshot =
        ServiceSnapshot(rt.id, rt.state, rt.pid, portOf(rt.id), rt.lastError)

    fun snapshots(): List<ServiceSnapshot> {
        val order = listOf(ServiceId.NGINX, ServiceId.APACHE, ServiceId.FTP, ServiceId.PHP, ServiceId.MYSQL)
        return synchronized(lock) { order.map { snapshot(runtimes.getValue(it)) } }
    }

    fun snapshotOf(id: ServiceId): ServiceSnapshot = synchronized(lock) { snapshot(runtimes.getValue(id)) }

    fun runningCount(): Int = synchronized(lock) {
        runtimes.values.count {
            it.state == ServiceState.RUNNING && (it.externalRunning || it.process?.isAlive == true)
        }
    }

    fun runningPids(): Set<Int> = synchronized(lock) {
        runtimes.values.mapNotNull { rt -> rt.pid?.takeIf { rt.process?.isAlive == true } }.toSet()
    }

    // -------------------------------------------------------------- control

    fun start(id: ServiceId): ServiceSnapshot {
        // A service left over from a crashed previous run may still hold the port;
        // clear such orphans before probing/starting (cheap /proc scan).
        if (rootfs.isInstalled()) {
            try {
                cleanupOrphans()
            } catch (_: Exception) {
            }
        }
        if (id == ServiceId.MYSQL && rootfs.isInstalled() && !File(paths.mysqlDir, "mysql").isDirectory) {
            // First launch: create the data directory and set the root password before starting.
            rootfs.initDatabaseIfNeeded()
        }
        var proc: Process? = null
        var pid: Int? = null
        synchronized(lock) {
            val rt = runtimes.getValue(id)
            if (rt.state == ServiceState.RUNNING || rt.state == ServiceState.STARTING) return snapshot(rt)
            if (!rootfs.isInstalled()) throw IllegalStateException("rootfs 尚未安装，请先完成首次配置")
            val binary = binaryOf(id)
            if (id != ServiceId.FTP && binary == null) {
                throw IllegalStateException(
                    "未找到 ${id.displayName} 可执行文件（APK 的 jniLibs 缺少该二进制，或 rootfs 数据不完整）",
                )
            }
            val port = portOf(id)
            // Check the exact address the service is about to bind.
            val bindHost = if (settings.lanEnabled &&
                (id == ServiceId.NGINX || id == ServiceId.APACHE || id == ServiceId.FTP)
            ) {
                "0.0.0.0"
            } else {
                "127.0.0.1"
            }
            if (!ProcUtils.isPortAvailable(port, bindHost)) {
                rt.state = ServiceState.ERROR
                rt.lastError = "端口 $port 已被占用"
                emit(rt)
                throw IllegalStateException("端口 $port 已被占用")
            }
            rt.state = ServiceState.STARTING
            rt.lastError = null
            emit(rt)
            try {
                if (id == ServiceId.FTP) {
                    val host = if (settings.lanEnabled) "0.0.0.0" else "127.0.0.1"
                    ftpServer.start(host, port, settings.ftpUser, settings.ftpPassword, paths.sitesDir)
                    rt.externalRunning = true
                    rt.state = ServiceState.RUNNING
                    logBus.append(id.id, "--- 已启动 FTP (端口=$port, 用户=${settings.ftpUser}, 目录=sites) ---")
                    emit(rt)
                    notifyActivity()
                    return snapshot(rt)
                }
                rootfs.regenerateConfigs()
                val pb = ProcessBuilder(listOf(binary!!.absolutePath) + argsOf(id))
                pb.directory(paths.rootfsDir)
                pb.redirectErrorStream(true)
                pb.environment().putAll(RuntimeEnv.build(paths, settings))
                val started = pb.start()
                proc = started
                pid = ProcUtils.pidOf(started)
                rt.process = started
                rt.pid = pid
                rt.state = ServiceState.RUNNING
                logBus.append(id.id, "--- 已启动 ${id.displayName} (pid=$pid, 端口=$port) ---")
                emit(rt)
            } catch (e: Exception) {
                rt.process = null
                rt.pid = null
                rt.state = ServiceState.ERROR
                rt.lastError = e.message ?: "启动失败"
                emit(rt)
                throw e
            }
            notifyActivity()
        }
        startPump(runtimes.getValue(id), proc!!, id)
        return snapshotOf(id)
    }

    private fun startPump(rt: Runtime, proc: Process, id: ServiceId) {
        Thread({
            try {
                proc.inputStream.bufferedReader().use { reader ->
                    while (true) {
                        val line = reader.readLine() ?: break
                        logBus.append(id.id, line)
                    }
                }
            } catch (_: Exception) {
            }
        }, "glassweb-log-${id.id}").apply { isDaemon = true; start() }

        Thread({
            val code = try {
                proc.waitFor()
            } catch (_: Exception) {
                -1
            }
            synchronized(lock) {
                if (rt.process === proc) {
                    val wasStopping = rt.state == ServiceState.STOPPING
                    rt.process = null
                    rt.pid = null
                    rt.state = if (wasStopping) ServiceState.STOPPED else ServiceState.ERROR
                    if (!wasStopping) rt.lastError = "进程意外退出 (exit=$code)"
                    logBus.append(
                        id.id,
                        if (wasStopping) "--- 已停止 ${id.displayName} ---"
                        else "--- ${id.displayName} 意外退出 (exit=$code) ---",
                    )
                    emit(rt)
                }
            }
            notifyActivity()
        }, "glassweb-wait-${id.id}").apply { isDaemon = true; start() }
    }

    fun stop(id: ServiceId): ServiceSnapshot {
        var proc: Process? = null
        var pid: Int? = null
        synchronized(lock) {
            val rt = runtimes.getValue(id)
            if (rt.externalRunning) {
                if (rt.state != ServiceState.STOPPED) {
                    ftpServer.stop()
                    rt.externalRunning = false
                    rt.state = ServiceState.STOPPED
                    rt.lastError = null
                    logBus.append(id.id, "--- 已停止 FTP ---")
                    emit(rt)
                }
                notifyActivity()
                return snapshot(rt)
            }
            if (rt.process == null || rt.state == ServiceState.STOPPED || rt.state == ServiceState.ERROR) {
                rt.process = null
                rt.pid = null
                rt.state = ServiceState.STOPPED
                rt.lastError = null
                emit(rt)
                notifyActivity()
                return snapshot(rt)
            }
            rt.state = ServiceState.STOPPING
            emit(rt)
            proc = rt.process
            pid = rt.pid
        }
        if (proc != null && pid != null) {
            ProcUtils.killTree(pid, OsConstants.SIGTERM)
            try {
                proc.waitFor(4, TimeUnit.SECONDS)
            } catch (_: InterruptedException) {
            }
            if (proc.isAlive) {
                ProcUtils.killTree(pid, OsConstants.SIGKILL)
                try {
                    proc.waitFor(2, TimeUnit.SECONDS)
                } catch (_: InterruptedException) {
                }
                if (proc.isAlive) proc.destroyForcibly()
            }
        }
        synchronized(lock) {
            val rt = runtimes.getValue(id)
            if (rt.process === proc) {
                rt.process = null
                rt.pid = null
                rt.state = ServiceState.STOPPED
                rt.lastError = null
                emit(rt)
            }
        }
        notifyActivity()
        return snapshotOf(id)
    }

    fun restart(id: ServiceId): ServiceSnapshot {
        stop(id)
        // Wait until the listening socket is really released (workers may still be exiting).
        val port = portOf(id)
        val host = if (settings.lanEnabled &&
            (id == ServiceId.NGINX || id == ServiceId.APACHE || id == ServiceId.FTP)
        ) {
            "0.0.0.0"
        } else {
            "127.0.0.1"
        }
        val deadline = System.currentTimeMillis() + 2500
        while (System.currentTimeMillis() < deadline && !ProcUtils.isPortAvailable(port, host)) {
            Thread.sleep(100)
        }
        return start(id)
    }

    fun startAll(): Map<String, Any?> {
        val errors = ArrayList<String>()
        // Dependencies first: database, then PHP, then the web servers that proxy to PHP.
        for (id in listOf(ServiceId.MYSQL, ServiceId.PHP, ServiceId.FTP, ServiceId.APACHE, ServiceId.NGINX)) {
            try {
                start(id)
            } catch (e: Exception) {
                errors.add("${id.displayName}: ${e.message}")
            }
        }
        return mapOf("services" to snapshots().map { it.toMap() }, "errors" to errors)
    }

    fun stopAll(): Map<String, Any?> {
        for (id in listOf(ServiceId.NGINX, ServiceId.APACHE, ServiceId.FTP, ServiceId.PHP, ServiceId.MYSQL)) {
            try {
                stop(id)
            } catch (_: Exception) {
            }
        }
        return mapOf("services" to snapshots().map { it.toMap() }, "errors" to emptyList<String>())
    }

    /**
     * Kills processes left behind by a previous run that was killed without cleanup.
     * Match on the app files directory: nginx (-p rootfs), php-fpm (-y conf) and
     * mariadbd (--defaults-file) all carry paths inside it, so a leftover php-fpm or
     * mariadbd holding 9000/3306 is found as well (matching only the rootfs dir missed them).
     */
    fun cleanupOrphans(): Int = ProcUtils.killOrphans(
        paths.filesDir.absolutePath,
        runningPids(),
        // Process titles rewritten by the daemons themselves (their workers no longer
        // contain the app path, so they would otherwise survive and keep ports bound).
        listOf(
            "nginx: worker process",
            "nginx: master process",
            "nginx: cache manager process",
            "nginx: cache loader process",
            "php-fpm: pool",
            "php-fpm: master process",
            "mariadbd",
            "mysqld",
        ),
    )

    fun applySettings() {
        rootfs.regenerateConfigs()
    }

    /**
     * Restarts the given services if they are currently running (used after
     * websites or port routes changed so the new config takes effect).
     */
    fun restartRunning(vararg ids: ServiceId) {
        for (id in ids) {
            val rt = synchronized(lock) { runtimes.getValue(id) }
            if (rt.state == ServiceState.RUNNING) {
                try {
                    restart(id)
                } catch (e: Exception) {
                    logBus.append(id.id, "重启失败: ${e.message}")
                }
            }
        }
    }

    private fun emit(rt: Runtime) {
        onStateChanged?.invoke(snapshot(rt))
    }

    private fun notifyActivity() {
        onActivityChanged?.invoke(runningCount())
    }
}
