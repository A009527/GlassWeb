package com.glassweb.app.engine

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

/**
 * Bridge between Flutter and the native server engine.
 *
 * Methods are handled on a background thread pool; events are pushed to Flutter
 * on the main thread through three EventChannels.
 */
class ServerEnginePlugin(private val activity: Activity) : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var appContext: Context
    private var engine: ServerEngine? = null
    private val executor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var methodChannel: MethodChannel? = null
    private var serviceEvents: EventChannel? = null
    private var logEvents: EventChannel? = null
    private var rootfsEvents: EventChannel? = null

    private val serviceSink = AtomicReference<EventChannel.EventSink?>(null)
    private val logSink = AtomicReference<EventChannel.EventSink?>(null)
    private val rootfsSink = AtomicReference<EventChannel.EventSink?>(null)

    private var pendingImport: MethodChannel.Result? = null
    private var pendingTreePick: MethodChannel.Result? = null
    private var cachedManifestRaw: String? = null
    private var cachedManifestUrl: String? = null

    private val statsLock = Any()
    private var lastCpuTicks = -1L
    private var lastCpuTime = 0L

    // ------------------------------------------------------------ lifecycle

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        val eng = ServerEngine(appContext)
        engine = eng
        EngineHolder.engine = eng

        eng.logBus.listener = { service, line, ts ->
            mainHandler.post {
                logSink.get()?.success(mapOf("service" to service, "line" to line, "ts" to ts))
            }
        }
        eng.processManager.onStateChanged = { snapshot ->
            mainHandler.post { serviceSink.get()?.success(snapshot.toMap()) }
        }
        eng.processManager.onActivityChanged = { count ->
            mainHandler.post { updateForeground(count) }
        }
        eng.rootfs.listener = { event ->
            if (event["phase"] == "done") {
                executor.execute {
                    try {
                        eng.aux.ensureAuxTools()
                    } catch (_: Exception) {
                    }
                }
            }
            mainHandler.post { rootfsSink.get()?.success(event) }
        }

        val messenger = binding.binaryMessenger
        methodChannel = MethodChannel(messenger, "glassweb/engine").also {
            it.setMethodCallHandler(this)
        }
        serviceEvents = EventChannel(messenger, "glassweb/service_events").also {
            it.setStreamHandler(eventStreamHandler(serviceSink))
        }
        logEvents = EventChannel(messenger, "glassweb/log_events").also {
            it.setStreamHandler(eventStreamHandler(logSink))
        }
        rootfsEvents = EventChannel(messenger, "glassweb/rootfs_events").also {
            it.setStreamHandler(eventStreamHandler(rootfsSink))
        }

        executor.execute {
            try {
                eng.paths.ensureDataDirs()
                // Symlinks into nativeLibraryDir (files/tools/sh, mariadb, ...) are needed even
                // before the data rootfs is installed (terminal, early service starts).
                eng.paths.ensureToolsDir()
                eng.paths.ensureRootfsBinLinks()
                // Remove processes left behind by a run that died without cleanup.
                eng.processManager.cleanupOrphans()
                if (eng.rootfs.isInstalled()) eng.rootfs.initializeRuntime()
                // Adminer / phpMyAdmin / WebFace into the site document root (stamp-guarded).
                eng.aux.ensureAuxTools()
            } catch (_: Exception) {
                // Startup bootstrap must never crash the app; errors surface when a service starts.
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        serviceEvents?.setStreamHandler(null)
        logEvents?.setStreamHandler(null)
        rootfsEvents?.setStreamHandler(null)
        engine?.logBus?.listener = null
        engine?.processManager?.onStateChanged = null
        engine?.processManager?.onActivityChanged = null
        engine?.rootfs?.listener = null
        serviceSink.set(null)
        logSink.set(null)
        rootfsSink.set(null)
    }

    private fun eventStreamHandler(sink: AtomicReference<EventChannel.EventSink?>) =
        object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sink.set(events)
            }

            override fun onCancel(arguments: Any?) {
                sink.set(null)
            }
        }

    private fun updateForeground(runningCount: Int) {
        val eng = engine ?: return
        try {
            if (runningCount > 0) {
                val text = eng.processManager.snapshots()
                    .filter { it.state == ServiceState.RUNNING }
                    .joinToString(" · ") { "${it.id.displayName}:${it.port}" }
                ServerForegroundService.start(appContext, text.ifEmpty { "服务运行中" })
            } else {
                ServerForegroundService.stop(appContext)
            }
        } catch (_: Exception) {
            // On Android 12+ starting a foreground service from the background can be refused;
            // the services themselves keep running and the notification appears next time.
        }
    }

    // -------------------------------------------------------------- methods

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val eng = engine
        if (eng == null) {
            result.error("not_ready", "引擎尚未初始化", null)
            return
        }
        if (call.method == "importArchive") {
            startImportPicker(result)
            return
        }
        if (call.method == "rootfsPickLocalMirror") {
            startTreePicker(result)
            return
        }
        executor.execute {
            try {
                val value = handle(call, eng)
                mainHandler.post { result.success(value) }
            } catch (e: SecurityException) {
                mainHandler.post { result.error("security", e.message ?: "路径越界", null) }
            } catch (e: ManifestException) {
                mainHandler.post { result.error("manifest", e.message ?: "manifest 无效", null) }
            } catch (e: IllegalArgumentException) {
                mainHandler.post { result.error("invalid_argument", e.message ?: "参数无效", null) }
            } catch (e: IllegalStateException) {
                mainHandler.post { result.error("bad_state", e.message ?: "当前状态不允许该操作", null) }
            } catch (e: IOException) {
                mainHandler.post { result.error("io", e.message ?: "IO 错误", null) }
            } catch (e: Exception) {
                mainHandler.post { result.error("engine", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun handle(call: MethodCall, eng: ServerEngine): Any? {
        return when (call.method) {
            "getInfo" -> getInfo(eng)
            "getSettings" -> eng.settings.toMap()
            "updateSettings" -> updateSettings(call, eng)
            "getServices" -> eng.processManager.snapshots().map { it.toMap() }
            "startService" -> eng.processManager.start(serviceId(call)).toMap()
            "stopService" -> eng.processManager.stop(serviceId(call)).toMap()
            "restartService" -> eng.processManager.restart(serviceId(call)).toMap()
            "startAll" -> eng.processManager.startAll()
            "stopAll" -> eng.processManager.stopAll()
            "getServiceLogs" -> eng.logBus.lines(
                serviceId(call).id,
                call.argument<Int>("limit") ?: 200,
            )

            "clearServiceLogs" -> {
                eng.logBus.clear(serviceId(call).id)
                true
            }

            "getStats" -> stats(eng)
            "portAvailable" -> {
                val port = call.argument<Int>("port") ?: throw IllegalArgumentException("缺少 port")
                val host = call.argument<String>("host") ?: "127.0.0.1"
                ProcUtils.isPortAvailable(port, host)
            }

            "openUrl" -> {
                val url = call.argument<String>("url") ?: throw IllegalArgumentException("缺少 url")
                openUrl(url)
            }

            "rootfsStatus" -> eng.rootfs.statusMap()
            "rootfsIntegrity" -> eng.rootfs.checkIntegrity()
            "rootfsBundledManifest" -> {
                val manifest = eng.rootfs.bundledManifest()
                if (manifest == null) {
                    mapOf("available" to false)
                } else {
                    mapOf(
                        "available" to true,
                        "manifest" to manifest.toMap(),
                        "url" to RootfsManager.ASSET_SOURCE,
                    )
                }
            }

            "rootfsFetchManifest" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                if (url.isEmpty()) throw IllegalArgumentException("缺少 manifest 地址")
                val (manifest, raw) = eng.rootfs.fetchManifestWithRaw(url)
                cachedManifestRaw = raw
                cachedManifestUrl = url
                mapOf("manifest" to manifest.toMap(), "url" to url)
            }

            "rootfsInstall" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val effectiveUrl = url.ifEmpty { cachedManifestUrl ?: "" }
                when {
                    effectiveUrl == RootfsManager.ASSET_SOURCE -> {
                        val manifest = eng.rootfs.bundledManifest()
                            ?: throw IllegalStateException("APK 未内置 rootfs 数据")
                        eng.rootfs.startInstall(manifest, RootfsManager.ASSET_SOURCE)
                    }

                    effectiveUrl.startsWith("content://") -> {
                        val raw = cachedManifestRaw?.takeIf { cachedManifestUrl == effectiveUrl }
                            ?: throw IllegalStateException("请重新选择本地镜像目录")
                        eng.rootfs.startInstall(ManifestCodec.parse(raw), effectiveUrl)
                    }

                    effectiveUrl.isNotEmpty() && effectiveUrl != cachedManifestUrl -> {
                        val (fetched, raw) = eng.rootfs.fetchManifestWithRaw(effectiveUrl)
                        cachedManifestRaw = raw
                        cachedManifestUrl = effectiveUrl
                        eng.rootfs.startInstall(fetched, effectiveUrl)
                    }

                    else -> {
                        val raw = cachedManifestRaw ?: throw IllegalStateException("请先获取 manifest")
                        eng.rootfs.startInstall(ManifestCodec.parse(raw), cachedManifestUrl ?: effectiveUrl)
                    }
                }
            }

            "rootfsCancel" -> {
                eng.rootfs.cancelInstall()
                true
            }

            "rootfsRepair" -> eng.rootfs.startRepair()
            "rootfsRollback" -> eng.rootfs.rollback()

            "sitesList" -> eng.settings.sites().map { it.toMap() }
            "siteAdd" -> {
                val site = eng.settings.addSite(
                    call.argument<String>("name") ?: "",
                    call.argument<String>("dir") ?: "",
                    call.argument<Int>("port") ?: 0,
                    call.argument<String>("engine") ?: "nginx",
                )
                eng.processManager.applySettings()
                // Only the engine that serves this site needs a reload.
                val server = if (site.engine == "apache") ServiceId.APACHE else ServiceId.NGINX
                eng.processManager.restartRunning(server)
                site.toMap()
            }

            "siteRemove" -> {
                val id = call.argument<String>("id") ?: throw IllegalArgumentException("缺少 id")
                val deleteFiles = call.argument<Boolean>("deleteFiles") ?: true
                val removed = eng.settings.sites().firstOrNull { it.id == id }
                if (eng.settings.removeSite(id)) {
                    if (deleteFiles && removed != null && removed.dir.isNotBlank()) {
                        // Delete the site folder too (guarded so it can only be inside data/sites).
                        val dir = PathGuard.resolve(eng.paths.sitesDir, removed.dir)
                        if (dir != eng.paths.sitesDir && dir.exists()) dir.deleteRecursively()
                    }
                    eng.processManager.applySettings()
                    val server = if (removed?.engine == "apache") ServiceId.APACHE else ServiceId.NGINX
                    eng.processManager.restartRunning(server)
                }
                eng.settings.sites().map { it.toMap() }
            }

            "proxyList" -> eng.settings.proxyRoutes().map { it.toMap() }
            "proxyAdd" -> {
                val route = eng.settings.addProxyRoute(
                    call.argument<Int>("port") ?: 0,
                    call.argument<String>("target") ?: "",
                )
                eng.processManager.applySettings()
                eng.processManager.restartRunning(ServiceId.NGINX)
                route.toMap()
            }

            "proxyRemove" -> {
                val id = call.argument<String>("id") ?: throw IllegalArgumentException("缺少 id")
                if (eng.settings.removeProxyRoute(id)) {
                    eng.processManager.applySettings()
                    eng.processManager.restartRunning(ServiceId.NGINX)
                }
                eng.settings.proxyRoutes().map { it.toMap() }
            }

            "changeMysqlPassword" -> eng.aux.changeMysqlPassword(
                call.argument<String>("password") ?: throw IllegalArgumentException("缺少 password"),
            )

            "noipUpdate" -> eng.aux.noipUpdate()

            "listDir" -> eng.files.listDir(call.argument<String>("path") ?: "")
            "readTextFile" -> eng.files.readText(call.argument<String>("path") ?: "")
            "writeTextFile" -> {
                eng.files.writeText(
                    call.argument<String>("path") ?: throw IllegalArgumentException("缺少 path"),
                    call.argument<String>("content") ?: "",
                )
                true
            }

            "createDir" -> {
                eng.files.createDir(call.argument<String>("path") ?: throw IllegalArgumentException("缺少 path"))
                true
            }

            "deletePath" -> {
                eng.files.delete(call.argument<String>("path") ?: throw IllegalArgumentException("缺少 path"))
                true
            }

            "renamePath" -> {
                eng.files.rename(
                    call.argument<String>("path") ?: throw IllegalArgumentException("缺少 path"),
                    call.argument<String>("newName") ?: throw IllegalArgumentException("缺少 newName"),
                )
                true
            }

            "exportZip" -> eng.files.exportZip(call.argument<String>("path") ?: "")
            "runTerminal" -> eng.terminal.run(call.argument<String>("command") ?: "")
            "cancelTerminal" -> {
                eng.terminal.cancel()
                true
            }

            else -> throw IllegalArgumentException("未知方法: ${call.method}")
        }
    }

    private fun serviceId(call: MethodCall): ServiceId {
        val id = call.argument<String>("id") ?: throw IllegalArgumentException("缺少服务 id")
        return ServiceId.fromId(id) ?: throw IllegalArgumentException("未知服务: $id")
    }

    private fun getInfo(eng: ServerEngine): Map<String, Any?> {
        val versionName = try {
            appContext.packageManager.getPackageInfo(appContext.packageName, 0).versionName
        } catch (_: Exception) {
            null
        }
        return mapOf(
            "rootfsDir" to eng.paths.rootfsDir.absolutePath,
            "sitesDir" to eng.paths.sitesDir.absolutePath,
            "logsDir" to eng.paths.logsDir.absolutePath,
            "dataDir" to eng.paths.dataDir.absolutePath,
            "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"),
            "abis" to Build.SUPPORTED_ABIS.toList(),
            "appVersion" to versionName,
            "defaultManifestUrl" to SettingsStore.DEFAULT_MANIFEST_URL,
        )
    }

    private fun updateSettings(call: MethodCall, eng: ServerEngine): Map<String, Any?> {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
        val updated = eng.settings.update(args)
        if (args.keys.any { it in CONFIG_KEYS }) {
            eng.processManager.applySettings()
        }
        if (args.keys.any { it in FTP_KEYS }) {
            eng.processManager.restartRunning(ServiceId.FTP)
        }
        if (args.containsKey("keepAwake")) {
            val running = eng.processManager.runningCount()
            if (running > 0) updateForeground(running)
        }
        return updated
    }

    private fun openUrl(url: String): Boolean {
        val uri = Uri.parse(url)
        if (uri.scheme != "http" && uri.scheme != "https") {
            throw IllegalArgumentException("只允许打开 http/https 地址")
        }
        return try {
            val intent = Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            throw IOException("没有可用的浏览器")
        }
    }

    private fun stats(eng: ServerEngine): Map<String, Any?> {
        synchronized(statsLock) {
            val now = System.currentTimeMillis()
            val pids = eng.processManager.runningPids()
            var ticks = ProcUtils.cpuTicksOf(android.os.Process.myPid())
            var rssKb = ProcUtils.rssKbOf(android.os.Process.myPid())
            for (pid in pids) {
                ticks += ProcUtils.cpuTicksOf(pid)
                rssKb += ProcUtils.rssKbOf(pid)
            }
            val cores = Runtime.getRuntime().availableProcessors().coerceAtLeast(1)
            var cpu = 0.0
            if (lastCpuTicks >= 0 && now > lastCpuTime) {
                val deltaTicks = (ticks - lastCpuTicks).coerceAtLeast(0)
                val deltaSeconds = (now - lastCpuTime) / 1000.0
                // Linux reports cpu time in USER_HZ (100 ticks per second) per core.
                cpu = (deltaTicks / 100.0) / deltaSeconds / cores * 100.0
            }
            lastCpuTicks = ticks
            lastCpuTime = now
            return mapOf(
                "cpuPercent" to cpu.coerceIn(0.0, 100.0),
                "memoryMb" to rssKb / 1024.0,
                "runningCount" to eng.processManager.runningCount(),
                "timestamp" to now,
            )
        }
    }

    // ------------------------------------------------------ local mirror picker

    private fun startTreePicker(result: MethodChannel.Result) {
        if (pendingTreePick != null) {
            result.error("busy", "已有目录选择进行中", null)
            return
        }
        pendingTreePick = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                )
            }
            activity.startActivityForResult(intent, REQUEST_PICK_TREE)
        } catch (e: Exception) {
            pendingTreePick = null
            result.error("picker", e.message ?: "无法打开目录选择器", null)
        }
    }

    private fun handleTreePick(resultCode: Int, data: Intent?): Boolean {
        val result = pendingTreePick ?: return true
        pendingTreePick = null
        val eng = engine
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || eng == null) {
            result.success(mapOf("cancelled" to true))
            return true
        }
        try {
            activity.contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: Exception) {
            // Some providers do not offer persistable permission; the install still works now.
        }
        executor.execute {
            try {
                val (name, text) = SafTree.findManifest(appContext, uri)
                    ?: throw ManifestException("所选目录中没有找到 manifest.json（或 manifest.local.json）")
                val manifest = ManifestCodec.parse(text)
                if (!ArchMatcher.matches(manifest.arch, Build.SUPPORTED_ABIS.toList())) {
                    throw ManifestException(
                        "rootfs 架构 ${manifest.arch} 与当前设备 (${Build.SUPPORTED_ABIS.joinToString()}) 不兼容",
                    )
                }
                cachedManifestRaw = text
                cachedManifestUrl = uri.toString()
                mainHandler.post {
                    result.success(
                        mapOf(
                            "manifest" to manifest.toMap(),
                            "url" to uri.toString(),
                            "manifestFile" to name,
                        ),
                    )
                }
            } catch (e: ManifestException) {
                mainHandler.post { result.error("manifest", e.message ?: "manifest 无效", null) }
            } catch (e: Exception) {
                mainHandler.post { result.error("io", e.message ?: "读取目录失败", null) }
            }
        }
        return true
    }

    // ----------------------------------------------------------- file picker

    private fun startImportPicker(result: MethodChannel.Result) {
        if (pendingImport != null) {
            result.error("busy", "已有文件选择进行中", null)
            return
        }
        pendingImport = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            }
            activity.startActivityForResult(intent, REQUEST_IMPORT_ARCHIVE)
        } catch (e: Exception) {
            pendingImport = null
            result.error("picker", e.message ?: "无法打开文件选择器", null)
        }
    }

    /** Called from MainActivity.onActivityResult. Returns true when consumed. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQUEST_PICK_TREE) return handleTreePick(resultCode, data)
        if (requestCode != REQUEST_IMPORT_ARCHIVE) return false
        val result = pendingImport ?: return true
        pendingImport = null
        val eng = engine
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || eng == null) {
            result.success(mapOf("cancelled" to true))
            return true
        }
        executor.execute {
            try {
                val value = eng.files.importArchive(uri)
                mainHandler.post { result.success(value) }
            } catch (e: SecurityException) {
                mainHandler.post { result.error("security", e.message ?: "路径越界", null) }
            } catch (e: IOException) {
                mainHandler.post { result.error("io", e.message ?: "导入失败", null) }
            } catch (e: Exception) {
                mainHandler.post { result.error("engine", e.message ?: e.toString(), null) }
            }
        }
        return true
    }

    companion object {
        private const val REQUEST_IMPORT_ARCHIVE = 4107
        private const val REQUEST_PICK_TREE = 4108
        private val CONFIG_KEYS = setOf("nginxPort", "apachePort", "phpPort", "mysqlPort", "lanEnabled")
        private val FTP_KEYS = setOf("ftpPort", "ftpUser", "ftpPassword", "lanEnabled")
    }
}
