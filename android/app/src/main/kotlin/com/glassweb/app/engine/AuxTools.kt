package com.glassweb.app.engine

import android.content.Context
import android.util.Base64
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Bundled web helper tools (Adminer, phpMyAdmin, WebFace) and small auxiliary
 * actions shown under "辅助工具": MariaDB root password change and No-IP update.
 */
class AuxTools(
    private val context: Context,
    private val paths: EnginePaths,
    private val settings: SettingsStore,
    private val logBus: LogBus,
) {
    /**
     * Copies the assets/aux folder into the site document root so they are reachable from
     * the default site (sites/adminer.php, sites/phpmyadmin/, sites/webface.php).
     * Uses a version stamp so the (larger) phpMyAdmin tree is only copied once per update.
     */
    fun ensureAuxTools() {
        paths.sitesDir.mkdirs()
        try {
            val version = try {
                context.assets.open("aux/VERSION").bufferedReader().use { it.readText().trim() }
            } catch (_: Exception) {
                "1"
            }
            // Kept in data/ (not in the document root) so it doesn't show up in the site file list.
            val stamp = File(paths.dataDir, ".glassweb-aux-version")
            val legacyStamp = File(paths.sitesDir, ".glassweb-aux-version")
            if (legacyStamp.exists()) legacyStamp.delete()
            val current = try {
                if (stamp.isFile) stamp.readText().trim() else ""
            } catch (_: Exception) {
                ""
            }
            if (current == version) return
            copyAssetDir("aux", paths.sitesDir)
            stamp.writeText(version)
        } catch (e: Exception) {
            logBus.append("init", "复制辅助工具失败: ${e.message}")
        }
    }

    private fun copyAssetDir(assetPath: String, dest: File) {
        val entries = context.assets.list(assetPath) ?: return
        dest.mkdirs()
        for (name in entries) {
            val childAsset = "$assetPath/$name"
            val childDest = File(dest, name)
            val sub = context.assets.list(childAsset) ?: emptyArray()
            if (sub.isNotEmpty()) {
                copyAssetDir(childAsset, childDest)
            } else {
                childDest.parentFile?.mkdirs()
                context.assets.open(childAsset).use { input ->
                    childDest.outputStream().use { output -> input.copyTo(output, 64 * 1024) }
                }
            }
        }
    }

    /** Changes the MariaDB root password for localhost, 127.0.0.1 and ::1 in one go. */
    fun changeMysqlPassword(newPassword: String): Boolean {
        require(newPassword.length >= 8) { "密码至少 8 位" }
        require(newPassword.all { it.isLetterOrDigit() }) { "密码只能包含字母和数字" }
        val old = settings.mysqlRootPassword
        val socket = paths.mysqlSocketFile()
        if (!socket.exists()) throw IllegalStateException("请先启动 MariaDB 服务")
        val client = File(paths.toolsDir, "mariadb").takeIf { it.exists() }
            ?: RuntimeEnv.resolveBinary(paths.rootfsDir, "bin/mariadb", "bin/mysql")
            ?: throw IllegalStateException("未找到 MariaDB 客户端")
        val sql = buildString {
            for (host in listOf("localhost", "127.0.0.1", "::1")) {
                append("ALTER USER 'root'@'$host' IDENTIFIED BY '$newPassword'; ")
            }
            append("FLUSH PRIVILEGES;")
        }
        val pb = ProcessBuilder(
            client.absolutePath,
            "--no-defaults",
            "--protocol=SOCKET",
            "--socket=${socket.absolutePath}",
            "-u", "root",
            "-p$old",
            "-e", sql,
        ).directory(paths.rootfsDir).redirectErrorStream(true)
        pb.environment().putAll(RuntimeEnv.build(paths, settings))
        val proc = pb.start()
        val out = proc.inputStream.bufferedReader().use { it.readText() }
        val code = proc.waitFor()
        if (code != 0) throw IOException("修改密码失败: ${out.takeLast(300)}")
        settings.setMysqlRootPassword(newPassword)
        logBus.append("mysql", "已修改 MariaDB root 密码")
        return true
    }

    /** Sends an update request to No-IP dynamic DNS and returns its reply. */
    fun noipUpdate(): String {
        val host = settings.noipHostname.trim()
        val user = settings.noipUser.trim()
        val pass = settings.noipPassword
        if (host.isEmpty() || user.isEmpty() || pass.isEmpty()) {
            throw IllegalStateException("请先在 No-IP 设置中填写主机名、用户名和密码")
        }
        val url = URL(
            "https://dynupdate.no-ip.com/nic/update?hostname=" + URLEncoder.encode(host, "UTF-8"),
        )
        val conn = url.openConnection() as HttpURLConnection
        conn.connectTimeout = 10_000
        conn.readTimeout = 15_000
        conn.setRequestProperty("User-Agent", "GlassWeb/1.0 $user")
        conn.setRequestProperty(
            "Authorization",
            "Basic " + Base64.encodeToString("$user:$pass".toByteArray(), Base64.NO_WRAP),
        )
        try {
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }?.trim().orEmpty()
            if (code !in 200..299) throw IOException("No-IP 返回 HTTP $code: ${text.take(120)}")
            return text.ifEmpty { "已更新" }
        } finally {
            conn.disconnect()
        }
    }
}
