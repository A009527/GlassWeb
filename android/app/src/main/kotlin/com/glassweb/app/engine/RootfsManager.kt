package com.glassweb.app.engine

import android.content.Context
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class CancelledException : Exception("cancelled")

/**
 * Owns the downloaded runtime ("rootfs"): manifest fetching, resumable downloads,
 * sha256 verification, extraction, atomic activation, rollback and database bootstrap.
 */
class RootfsManager(
    private val context: Context,
    private val paths: EnginePaths,
    private val settings: SettingsStore,
    private val logBus: LogBus,
) {
    private class InstallJob(val manifest: RootfsManifest, val manifestUrl: String) {
        val cancelled = AtomicBoolean(false)
        @Volatile
        var thread: Thread? = null
    }

    @Volatile
    var listener: ((Map<String, Any?>) -> Unit)? = null

    private val stateLock = Any()
    private var status: String = "idle"
    private var job: InstallJob? = null

    // ---------------------------------------------------------------- status

    private fun installedMeta(): JSONObject? {
        val meta = paths.installMetaFile
        if (!meta.isFile) return null
        return try {
            JSONObject(meta.readText())
        } catch (_: Exception) {
            null
        }
    }

    private fun criticalFilesFrom(meta: JSONObject): List<String> {
        val arr = meta.optJSONArray("criticalFiles") ?: return emptyList()
        return (0 until arr.length()).mapNotNull { arr.optString(it).trim().ifEmpty { null } }
    }

    fun installedManifest(): RootfsManifest? {
        val meta = installedMeta() ?: return null
        return try {
            ManifestCodec.parse(meta.toString())
        } catch (_: Exception) {
            null
        }
    }

    fun isInstalled(): Boolean = isInstalled(installedMeta())

    /** Same check as [isInstalled] but reuses metadata the caller already parsed. */
    private fun isInstalled(meta: JSONObject?): Boolean {
        if (!paths.rootfsDir.isDirectory) return false
        if (meta == null) return false
        val critical = criticalFilesFrom(meta)
        if (critical.isEmpty()) return File(paths.rootfsDir, "bin").isDirectory
        return critical.all { File(paths.rootfsDir, it).isFile }
    }

    fun statusMap(): Map<String, Any?> {
        val meta = installedMeta()
        val manifest = try {
            meta?.let { ManifestCodec.parse(it.toString()) }
        } catch (_: Exception) {
            null
        }
        // Compute once from the metadata we already read instead of calling isInstalled()
        // which would read and parse the JSON a second time on every status poll.
        val installed = isInstalled(meta)
        return synchronized(stateLock) {
            mapOf(
                "installed" to installed,
                "installedVersion" to meta?.optString("version")?.ifEmpty { null },
                "installedAt" to meta?.optLong("installedAt", 0L)?.takeIf { it > 0 },
                "arch" to manifest?.arch,
                "sourceUrl" to meta?.optString("sourceUrl")?.ifEmpty { null },
                "criticalFiles" to (manifest?.criticalFiles ?: emptyList()),
                "canRollback" to paths.previousDir.isDirectory,
                "status" to status,
                "deviceAbis" to Build.SUPPORTED_ABIS.toList(),
                "downloadCacheBytes" to dirSize(paths.downloadsDir),
                "defaultManifestUrl" to settings.manifestUrl,
            )
        }
    }

    /** Re-hashes critical files and reports any that are missing or modified. */
    fun checkIntegrity(): Map<String, Any?> {
        val problems = ArrayList<String>()
        if (!paths.rootfsDir.isDirectory) {
            return mapOf("ok" to false, "problems" to listOf("rootfs 尚未安装"))
        }
        val meta = installedMeta()
        if (meta == null) problems.add("安装元数据缺失")
        val expected = readIntegrityHashes()
        val critical = meta?.let { criticalFilesFrom(it) } ?: emptyList()
        for (rel in (critical + expected.keys).distinct()) {
            val file = try {
                PathGuard.resolve(paths.rootfsDir, rel)
            } catch (_: SecurityException) {
                problems.add("非法路径: $rel")
                continue
            }
            if (!file.isFile) {
                problems.add("缺少文件: $rel")
                continue
            }
            val want = expected[rel] ?: continue
            if (!want.equals(sha256Of(file), ignoreCase = true)) {
                problems.add("文件已被修改: $rel")
            }
        }
        return mapOf("ok" to problems.isEmpty(), "problems" to problems)
    }

    // --------------------------------------------------------------- manifest

    @Throws(IOException::class, ManifestException::class)
    fun fetchManifest(url: String): RootfsManifest = fetchManifestWithRaw(url).first

    /** Fetches the manifest and also returns the raw JSON text so it can be re-parsed later. */
    @Throws(IOException::class, ManifestException::class)
    fun fetchManifestWithRaw(url: String): Pair<RootfsManifest, String> {
        val text = httpGetText(url, 512 * 1024)
        val manifest = ManifestCodec.parse(text)
        if (!ArchMatcher.matches(manifest.arch, Build.SUPPORTED_ABIS.toList())) {
            throw ManifestException(
                "rootfs 架构 ${manifest.arch} 与当前设备 (${Build.SUPPORTED_ABIS.joinToString()}) 不兼容",
            )
        }
        return manifest to text
    }

    private fun httpGetText(url: String, maxBytes: Int): String {
        val conn = openWithRedirects(url)
        try {
            val code = conn.responseCode
            if (code != HttpURLConnection.HTTP_OK) throw IOException("获取 manifest 失败: HTTP $code")
            val bytes = conn.inputStream.use { input ->
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(16 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    out.write(buf, 0, n)
                    if (out.size() > maxBytes) throw IOException("manifest 文件过大")
                }
                out.toByteArray()
            }
            return String(bytes, Charsets.UTF_8)
        } finally {
            conn.disconnect()
        }
    }

    private fun openWithRedirects(rawUrl: String, rangeStart: Long = 0L): HttpURLConnection {
        var current = URL(rawUrl)
        var redirects = 0
        while (true) {
            val conn = current.openConnection() as HttpURLConnection
            conn.connectTimeout = 15_000
            conn.readTimeout = 30_000
            conn.instanceFollowRedirects = false
            conn.useCaches = false
            conn.setRequestProperty("User-Agent", "GlassWeb/1.0 (Android)")
            if (rangeStart > 0) conn.setRequestProperty("Range", "bytes=$rangeStart-")
            val code = conn.responseCode
            if (code in intArrayOf(301, 302, 303, 307, 308) && redirects < 5) {
                val location = conn.getHeaderField("Location")
                conn.disconnect()
                if (location.isNullOrBlank()) throw IOException("重定向缺少 Location")
                current = URL(current, location)
                redirects++
                continue
            }
            return conn
        }
    }

    // ---------------------------------------------------------------- install

    /** Manifest of the data rootfs bundled in APK assets (assets/rootfs/manifest.json). */
    fun bundledManifest(): RootfsManifest? = try {
        val text = context.assets.open("rootfs/manifest.json").bufferedReader().use { it.readText() }
        val manifest = ManifestCodec.parse(text)
        if (ArchMatcher.matches(manifest.arch, Build.SUPPORTED_ABIS.toList())) manifest else null
    } catch (_: Exception) {
        null
    }

    fun startInstall(manifest: RootfsManifest, manifestUrl: String): Boolean {
        if (!ArchMatcher.matches(manifest.arch, Build.SUPPORTED_ABIS.toList())) {
            throw ManifestException(
                "rootfs 架构 ${manifest.arch} 与当前设备 (${Build.SUPPORTED_ABIS.joinToString()}) 不兼容",
            )
        }
        synchronized(stateLock) {
            if (job != null) throw IllegalStateException("已有安装任务正在进行")
            val newJob = InstallJob(manifest, manifestUrl)
            job = newJob
            status = "preparing"
            val thread = Thread({ runInstall(newJob) }, "glassweb-rootfs-install")
            newJob.thread = thread
            thread.start()
        }
        return true
    }

    /** Re-downloads the currently installed version to repair a damaged rootfs. */
    fun startRepair(): Boolean {
        val meta = installedMeta() ?: throw IllegalStateException("没有已安装的 rootfs 可供修复")
        val manifest = installedManifest() ?: throw IllegalStateException("安装元数据已损坏，请重新安装")
        val sourceUrl = meta.optString("sourceUrl").ifEmpty { settings.manifestUrl }
        return startInstall(manifest, sourceUrl)
    }

    fun cancelInstall() {
        synchronized(stateLock) { job?.cancelled?.set(true) }
    }

    private fun runInstall(current: InstallJob) {
        val manifest = current.manifest
        try {
            paths.ensureDataDirs()
            emit("preparing", "准备安装 rootfs ${manifest.version}")
            paths.stagingDir.deleteRecursively()
            if (!paths.stagingDir.mkdirs()) throw IOException("无法创建临时目录")

            var completedBytes = 0L
            val totalBytes = manifest.totalSize
            for (component in manifest.components) {
                checkCancelled(current)
                emit(
                    "downloading",
                    "下载 ${component.name} ${component.version}",
                    componentId = component.id,
                    componentName = component.name,
                    downloadedBytes = completedBytes,
                    totalBytes = totalBytes,
                )
                val archive = downloadComponent(current, component, completedBytes, totalBytes)
                checkCancelled(current)
                emit(
                    "verifying",
                    "校验 ${component.name}",
                    componentId = component.id,
                    componentName = component.name,
                    downloadedBytes = completedBytes + component.size,
                    totalBytes = totalBytes,
                )
                verifyArchive(archive, component)
                emit(
                    "extracting",
                    "解压 ${component.name}",
                    componentId = component.id,
                    componentName = component.name,
                    downloadedBytes = completedBytes + component.size,
                    totalBytes = totalBytes,
                )
                ArchiveExtractor.extract(archive, paths.stagingDir)
                completedBytes += component.size
            }

            checkCancelled(current)
            val missing = manifest.criticalFiles.filter { !File(paths.stagingDir, it).isFile }
            if (missing.isNotEmpty()) {
                throw IOException("rootfs 缺少关键文件: ${missing.joinToString()}")
            }
            makeBinariesExecutable(paths.stagingDir)

            emit("installing", "启用新版本 ${manifest.version}", downloadedBytes = completedBytes, totalBytes = totalBytes)
            swapInStaging()
            writeInstallMeta(current)
            writeIntegrityHashes(manifest.criticalFiles)

            emit("initializing", "初始化运行环境", downloadedBytes = completedBytes, totalBytes = totalBytes)
            initializeRuntime()

            synchronized(stateLock) { status = "done" }
            emit(
                "done",
                "rootfs ${manifest.version} 安装完成",
                downloadedBytes = completedBytes,
                totalBytes = totalBytes,
                manifest = manifest.toMap(),
            )
        } catch (_: CancelledException) {
            synchronized(stateLock) { status = "cancelled" }
            emit("cancelled", "已取消安装")
            paths.stagingDir.deleteRecursively()
        } catch (e: Exception) {
            synchronized(stateLock) { status = "error" }
            emit("error", e.message ?: "安装失败", error = e.message ?: e.toString())
            paths.stagingDir.deleteRecursively()
        } finally {
            synchronized(stateLock) { job = null }
        }
    }

    private fun checkCancelled(current: InstallJob) {
        if (current.cancelled.get()) throw CancelledException()
    }

    private fun downloadComponent(
        current: InstallJob,
        component: RootfsComponent,
        completedBytes: Long,
        totalBytes: Long,
    ): File {
        val target = File(paths.downloadsDir, component.filename)
        val part = File(paths.downloadsDir, component.filename + ".part")
        paths.downloadsDir.mkdirs()

        if (target.isFile && target.length() == component.size && sha256Of(target) == component.sha256) {
            return target
        }
        if (target.exists()) target.delete()

        // Data rootfs can come from three places: bundled APK assets, a folder picked
        // through SAF (content:// tree URI), or a plain HTTP(S) mirror.
        if (current.manifestUrl == ASSET_SOURCE || current.manifestUrl.startsWith("content://")) {
            copyLocalSource(current, component, part, completedBytes, totalBytes)
            if (component.size > 0 && part.length() != component.size) {
                throw IOException("${component.name} 大小不匹配: 期望 ${component.size}，实际 ${part.length()}")
            }
            if (!part.renameTo(target)) {
                part.copyTo(target, overwrite = true)
                part.delete()
            }
            return target
        }

        var existing = if (part.isFile) part.length() else 0L
        if (component.size > 0 && existing > component.size) {
            part.delete()
            existing = 0L
        }
        if (component.size > 0 && existing == component.size) {
            if (sha256Of(part) == component.sha256 && part.renameTo(target)) return target
            part.delete()
            existing = 0L
        }

        val conn = openWithRedirects(component.url, existing)
        val append: Boolean
        try {
            when (val code = conn.responseCode) {
                HttpURLConnection.HTTP_PARTIAL -> {
                    append = existing > 0
                }

                HttpURLConnection.HTTP_OK -> {
                    // The server ignored our Range header — start over.
                    existing = 0L
                    append = false
                }

                416 -> {
                    if (component.size > 0 && part.length() == component.size &&
                        sha256Of(part) == component.sha256 && part.renameTo(target)
                    ) {
                        return target
                    }
                    part.delete()
                    throw IOException("服务器拒绝续传 (HTTP 416)，请重试")
                }

                else -> throw IOException("下载 ${component.name} 失败: HTTP $code")
            }
        } catch (e: Exception) {
            conn.disconnect()
            throw e
        }

        var downloaded = existing
        var lastEmit = 0L
        try {
            conn.inputStream.use { input ->
                FileOutputStream(part, append).use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        checkCancelled(current)
                        val n = input.read(buffer)
                        if (n < 0) break
                        out.write(buffer, 0, n)
                        downloaded += n
                        val now = System.currentTimeMillis()
                        if (now - lastEmit >= 150) {
                            lastEmit = now
                            emit(
                                "downloading",
                                "下载 ${component.name} ${component.version}",
                                componentId = component.id,
                                componentName = component.name,
                                downloadedBytes = completedBytes + downloaded,
                                totalBytes = totalBytes,
                                componentBytes = downloaded,
                                componentTotal = component.size,
                            )
                        }
                    }
                }
            }
        } catch (e: CancelledException) {
            throw e
        } catch (e: IOException) {
            throw IOException("下载 ${component.name} 中断: ${e.message}", e)
        } finally {
            conn.disconnect()
        }

        if (component.size > 0 && part.length() != component.size) {
            throw IOException("${component.name} 大小不匹配: 期望 ${component.size}，实际 ${part.length()}")
        }
        if (!part.renameTo(target)) {
            part.copyTo(target, overwrite = true)
            part.delete()
        }
        return target
    }

    private fun copyLocalSource(
        current: InstallJob,
        component: RootfsComponent,
        part: File,
        completedBytes: Long,
        totalBytes: Long,
    ) {
        val builtin = current.manifestUrl == ASSET_SOURCE
        val label = if (builtin) "内置" else "本地目录"
        val input: java.io.InputStream = if (builtin) {
            // AAPT2 transparently gunzips assets ending in ".gz" (and drops the suffix), which
            // would break sha256 verification. Bundled archives are therefore stored as
            // "<filename>.bin" so the bytes stay identical to the data package.
            var opened: java.io.InputStream? = null
            for (candidate in listOf("rootfs/${component.filename}", "rootfs/${component.filename}.bin")) {
                try {
                    opened = context.assets.open(candidate)
                    break
                } catch (_: IOException) {
                    // try next candidate
                }
            }
            opened ?: throw IOException("APK 内置资源缺少 ${component.filename}")
        } else {
            val uri = SafTree.findChild(context, Uri.parse(current.manifestUrl), component.filename)
                ?: throw IOException("所选目录中缺少组件文件: ${component.filename}")
            context.contentResolver.openInputStream(uri)
                ?: throw IOException("无法读取 ${component.filename}")
        }
        var downloaded = 0L
        var lastEmit = 0L
        input.use { source ->
            FileOutputStream(part, false).use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    checkCancelled(current)
                    val n = source.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    downloaded += n
                    val now = System.currentTimeMillis()
                    if (now - lastEmit >= 150) {
                        lastEmit = now
                        emit(
                            "downloading",
                            "读取${label}组件 ${component.name} ${component.version}",
                            componentId = component.id,
                            componentName = component.name,
                            downloadedBytes = completedBytes + downloaded,
                            totalBytes = totalBytes,
                            componentBytes = downloaded,
                            componentTotal = component.size,
                        )
                    }
                }
            }
        }
    }

    private fun verifyArchive(archive: File, component: RootfsComponent) {
        val actual = sha256Of(archive)
        if (!actual.equals(component.sha256, ignoreCase = true)) {
            archive.delete()
            throw IOException("${component.name} sha256 校验失败（文件可能已损坏，已删除以便重新下载）")
        }
    }

    private fun makeBinariesExecutable(dir: File) {
        for (sub in listOf("bin", "sbin")) {
            val binDir = File(dir, sub)
            if (!binDir.isDirectory) continue
            binDir.listFiles()?.forEach { if (it.isFile) it.setExecutable(true, false) }
        }
    }

    private fun swapInStaging() {
        if (paths.previousDir.exists()) paths.previousDir.deleteRecursively()
        if (paths.rootfsDir.exists()) {
            if (!paths.rootfsDir.renameTo(paths.previousDir)) {
                paths.rootfsDir.copyRecursively(paths.previousDir, overwrite = true)
                paths.rootfsDir.deleteRecursively()
            }
        }
        if (!paths.stagingDir.renameTo(paths.rootfsDir)) {
            paths.stagingDir.copyRecursively(paths.rootfsDir, overwrite = true)
            paths.stagingDir.deleteRecursively()
        }
    }

    /** Activates the previous rootfs again (used when an update misbehaves). */
    fun rollback(): Map<String, Any?> {
        synchronized(stateLock) {
            if (job != null) throw IllegalStateException("安装进行中，无法回滚")
            if (!paths.previousDir.isDirectory) throw IllegalStateException("没有可回滚的上一版本")
            if (isAnyServiceRunning()) throw IllegalStateException("请先停止所有服务再回滚")
            val temp = File(paths.filesDir, "rootfs.rollback-tmp")
            if (temp.exists()) temp.deleteRecursively()
            if (paths.rootfsDir.exists() && !paths.rootfsDir.renameTo(temp)) {
                throw IOException("无法移动当前版本")
            }
            if (!paths.previousDir.renameTo(paths.rootfsDir)) {
                if (temp.exists()) temp.renameTo(paths.rootfsDir)
                throw IOException("无法恢复上一版本")
            }
            if (temp.exists()) temp.renameTo(paths.previousDir)
        }
        initializeRuntime()
        return statusMap()
    }

    private fun isAnyServiceRunning(): Boolean = runningChecker?.invoke() ?: false

    /** Wired by the plugin so rollback can refuse to run while services are active. */
    @Volatile
    var runningChecker: (() -> Boolean)? = null

    // ------------------------------------------------------------ metadata

    private fun writeInstallMeta(current: InstallJob) {
        val manifest = current.manifest
        val obj = JSONObject()
        obj.put("version", manifest.version)
        obj.put("arch", manifest.arch)
        if (manifest.notes != null) obj.put("notes", manifest.notes)
        if (manifest.minAppVersion != null) obj.put("minAppVersion", manifest.minAppVersion)
        obj.put("criticalFiles", JSONArray(manifest.criticalFiles))
        val components = JSONArray()
        for (c in manifest.components) {
            components.put(
                JSONObject().apply {
                    put("id", c.id)
                    put("name", c.name)
                    put("version", c.version)
                    put("url", c.url)
                    put("sha256", c.sha256)
                    put("size", c.size)
                    put("filename", c.filename)
                },
            )
        }
        obj.put("components", components)
        obj.put("installedAt", System.currentTimeMillis())
        obj.put("sourceUrl", current.manifestUrl)
        paths.installMetaFile.writeText(obj.toString(2))
    }

    private fun writeIntegrityHashes(criticalFiles: List<String>) {
        val hashes = JSONObject()
        for (rel in criticalFiles) {
            val file = File(paths.rootfsDir, rel)
            if (file.isFile) hashes.put(rel, sha256Of(file))
        }
        val root = JSONObject()
        root.put("files", hashes)
        root.put("generatedAt", System.currentTimeMillis())
        paths.integrityFile.writeText(root.toString(2))
    }

    private fun readIntegrityHashes(): Map<String, String> {
        val file = paths.integrityFile
        if (!file.isFile) return emptyMap()
        return try {
            val obj = JSONObject(file.readText()).optJSONObject("files") ?: return emptyMap()
            val result = HashMap<String, String>()
            for (key in obj.keys()) result[key] = obj.optString(key)
            result
        } catch (_: Exception) {
            emptyMap()
        }
    }

    // --------------------------------------------------------- runtime init

    /** (Re)generates configs, sample site and database files. Safe to call repeatedly. */
    fun initializeRuntime() {
        paths.ensureDataDirs()
        // Symlinks into nativeLibraryDir: busybox applets in files/tools and the real tool
        // names (mariadbd, mariadb ...) expected by mariadb-install-db under rootfs/bin.
        paths.ensureToolsDir()
        paths.ensureRootfsBinLinks()
        regenerateConfigs()
        ensureSampleSite()
        try {
            initDatabaseIfNeeded()
        } catch (e: Exception) {
            logBus.append("init", "数据库初始化失败: ${e.message}")
        }
    }

    fun regenerateConfigs() {
        paths.ensureDataDirs()
        val root = paths.rootfsDir
        val sites = settings.sites()
        val proxyRoutes = settings.proxyRoutes()
        for (site in sites) File(paths.sitesDir, site.dir).mkdirs()
        paths.nginxConfFile().writeText(
            ConfigGenerator.nginxConf(
                root, paths.sitesDir, paths.tmpDir, paths.logsDir,
                settings.nginxPort, settings.phpPort, settings.lanEnabled,
                sites, proxyRoutes,
            ),
        )
        paths.apacheConfFile().writeText(
            ConfigGenerator.apacheConf(
                root, paths.sitesDir, paths.tmpDir, paths.logsDir, paths.nativeLibDir,
                settings.apachePort, settings.phpPort, settings.lanEnabled, sites,
            ),
        )
        paths.phpFpmConfFile().writeText(
            ConfigGenerator.phpFpmConf(root, paths.tmpDir, paths.logsDir, settings.phpPort),
        )
        paths.phpIniFile().writeText(
            ConfigGenerator.phpIni(root, paths.tmpDir, paths.logsDir, paths.nativeLibDir),
        )
        paths.myCnfFile().writeText(
            ConfigGenerator.myCnf(root, paths.mysqlDir, paths.tmpDir, settings.mysqlPort, paths.nativeLibDir),
        )
    }

    fun ensureSampleSite() {
        paths.sitesDir.mkdirs()
        val index = File(paths.sitesDir, "index.php")
        val template = ConfigGenerator.sampleIndexPhp()
        if (!index.exists()) {
            index.writeText(template)
            return
        }
        // Refresh the built-in demo page when it is still our untouched sample (v1 had no marker),
        // but never overwrite a page the user edited or created.
        val existing = try {
            index.readText()
        } catch (_: Exception) {
            return
        }
        val isBuiltinSample = existing.contains("<!-- glassweb:builtin-sample") ||
            (
                existing.contains("GlassWeb 示例站点") &&
                    existing.contains("GlassWeb 已就绪") &&
                    existing.contains("本页面由手机本地的 Nginx 与 PHP 提供")
                )
        if (isBuiltinSample && existing != template) index.writeText(template)
    }

    /**
     * First-run MariaDB bootstrap: create the data directory, set a random root
     * password (for both localhost and 127.0.0.1) and create the demo database.
     * Returns true when the database is ready, false when the rootfs has no MariaDB.
     */
    @Synchronized
    fun initDatabaseIfNeeded(): Boolean {
        val root = paths.rootfsDir
        // mariadb-install-db is a shell script shipped in the data rootfs; it is executed
        // through BusyBox sh (scripts in the writable data dir cannot be exec'd directly).
        val installDb = RuntimeEnv.resolveBinary(root, "bin/mariadb-install-db", "bin/mysql_install_db")
            ?: return false
        val server = RuntimeEnv.resolveExecutable(paths, "libmariadbd.so", "bin/mariadbd", "bin/mysqld")
            ?: return false
        // The client picks its mode from argv[0], so prefer the files/tools/mariadb symlink.
        val client = File(paths.toolsDir, "mariadb").takeIf { it.exists() }
            ?: RuntimeEnv.resolveBinary(root, "bin/mariadb", "bin/mysql")
            ?: return false
        if (File(paths.mysqlDir, "mysql").isDirectory) return true

        paths.ensureDataDirs()
        paths.ensureToolsDir()
        paths.ensureRootfsBinLinks()
        regenerateConfigs()
        val env = RuntimeEnv.build(paths, settings)

        val installPb = ProcessBuilder(
            RuntimeEnv.shellCommand(paths) + listOf(
                installDb.absolutePath,
                "--basedir=${root.absolutePath}",
                "--datadir=${paths.mysqlDir.absolutePath}",
                "--auth-root-authentication-method=normal",
                "--skip-test-db",
            ),
        ).directory(root).redirectErrorStream(true)
        installPb.environment().putAll(env)
        val installProc = installPb.start()
        val installOut = installProc.inputStream.bufferedReader().use { it.readText() }
        val installCode = installProc.waitFor()
        if (installCode != 0) {
            throw IOException("mariadb-install-db 失败 (exit=$installCode): ${installOut.takeLast(400)}")
        }

        val socket = paths.mysqlSocketFile()
        socket.delete()
        val serverPb = ProcessBuilder(
            server.absolutePath,
            "--defaults-file=${paths.myCnfFile().absolutePath}",
            "--skip-networking",
            "--socket=${socket.absolutePath}",
            "--console",
        ).directory(root).redirectErrorStream(true)
        serverPb.environment().putAll(env)
        val serverProc = serverPb.start()
        Thread {
            try {
                serverProc.inputStream.bufferedReader().use { reader -> while (reader.readLine() != null) {} }
            } catch (_: Exception) {
            }
        }.apply { isDaemon = true; start() }

        try {
            var ready = false
            for (i in 0 until 160) {
                if (socket.exists()) {
                    ready = true
                    break
                }
                if (!serverProc.isAlive) break
                Thread.sleep(250)
            }
            if (!ready) throw IOException("MariaDB 初始化启动超时")

            val password = settings.mysqlRootPassword
            val sql = bootstrapSql(password)
            val clientPb = ProcessBuilder(
                client.absolutePath,
                "--no-defaults",
                "--protocol=SOCKET",
                "--socket=${socket.absolutePath}",
                "-u", "root",
                "--skip-password",
                "-e", sql,
            ).directory(root).redirectErrorStream(true)
            clientPb.environment().putAll(env)
            val clientProc = clientPb.start()
            val clientOut = clientProc.inputStream.bufferedReader().use { it.readText() }
            val clientCode = clientProc.waitFor()
            if (clientCode != 0) {
                throw IOException("设置 MariaDB root 密码失败: ${clientOut.takeLast(400)}")
            }
        } finally {
            ProcUtils.killTree(ProcUtils.pidOf(serverProc))
            serverProc.waitFor(3, TimeUnit.SECONDS)
            if (serverProc.isAlive) serverProc.destroyForcibly()
            socket.delete()
        }
        logBus.append("init", "MariaDB 数据目录初始化完成")
        return true
    }

    companion object {
        /** Pseudo URL stored in the install metadata for the data rootfs bundled in APK assets. */
        const val ASSET_SOURCE = "asset://bundled"

        /**
         * SQL executed once after mariadb-install-db to secure the server.
         *
         * Termux's mysql_system_tables_data.sql already pre-creates 'root'@'127.0.0.1' and
         * 'root'@'::1' with an empty password, so CREATE USER IF NOT EXISTS alone would leave
         * them passwordless (TCP logins from 127.0.0.1 then fail with error 1045). Each account
         * is therefore created if missing and then ALTERed so its password is always set.
         */
        fun bootstrapSql(password: String): String = buildString {
            append("ALTER USER 'root'@'localhost' IDENTIFIED BY '$password'; ")
            for (host in listOf("127.0.0.1", "::1")) {
                append("CREATE USER IF NOT EXISTS 'root'@'$host' IDENTIFIED BY '$password'; ")
                append("ALTER USER 'root'@'$host' IDENTIFIED BY '$password'; ")
                append("GRANT ALL PRIVILEGES ON *.* TO 'root'@'$host' WITH GRANT OPTION; ")
            }
            append("CREATE DATABASE IF NOT EXISTS app CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; ")
            append("FLUSH PRIVILEGES;")
        }
    }

    // ---------------------------------------------------------------- helpers

    fun sha256Of(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        // Build the hex string directly; "%02x".format per byte allocated a formatter
        // call for every byte and was noticeably slow for large rootfs archives.
        val bytes = digest.digest()
        val hex = "0123456789abcdef"
        val out = CharArray(bytes.size * 2)
        var i = 0
        for (b in bytes) {
            val v = b.toInt() and 0xff
            out[i++] = hex[v ushr 4]
            out[i++] = hex[v and 0x0f]
        }
        return String(out)
    }

    private fun dirSize(dir: File): Long {
        if (!dir.isDirectory) return 0L
        return dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
    }

    private fun emit(
        phase: String,
        message: String,
        componentId: String? = null,
        componentName: String? = null,
        downloadedBytes: Long = 0L,
        totalBytes: Long = 0L,
        componentBytes: Long = 0L,
        componentTotal: Long = 0L,
        error: String? = null,
        manifest: Map<String, Any?>? = null,
    ) {
        val percent = if (totalBytes > 0) {
            (downloadedBytes.toDouble() / totalBytes * 100).coerceIn(0.0, 100.0)
        } else {
            null
        }
        val map = mutableMapOf<String, Any?>(
            "phase" to phase,
            "message" to message,
            "componentId" to componentId,
            "componentName" to componentName,
            "downloadedBytes" to downloadedBytes,
            "totalBytes" to totalBytes,
            "percent" to percent,
            "componentBytes" to componentBytes,
            "componentTotal" to componentTotal,
            "error" to error,
            "timestamp" to System.currentTimeMillis(),
        )
        if (manifest != null) map["manifest"] = manifest
        listener?.invoke(map)
    }
}
