package com.glassweb.app.engine

import android.content.Context
import java.io.File

/**
 * Every directory the engine uses.
 *
 * Since Android 10 (API 29) apps may only execute code from the APK's native library
 * directory, so the service executables (nginx, php-fpm, mariadbd, busybox ...) ship
 * as `lib*.so` in jniLibs (see docs/runtime-compat.md). Everything else lives in the
 * app-private files directory:
 *
 * layout:
 *   nativeLibraryDir      extracted APK libraries: libnginx.so, libphp-fpm.so, lib*.so deps
 *   files/tools           symlinks (sh, cat, mariadb ...) pointing into nativeLibraryDir,
 *                         so busybox applets and argv[0]-sensitive tools get sane names
 *   files/rootfs          downloaded data rootfs (share/mariadb, share/nginx, scripts ...);
 *                         legacy packages may still carry bin/ binaries as a fallback
 *   files/rootfs.next     staging dir used while installing an update
 *   files/rootfs.prev     previous rootfs kept for rollback
 *   files/downloads       downloaded component archives (.part files support resume)
 *   files/data/sites      document root
 *   files/data/mysql      database files (never touched by rootfs updates)
 *   files/data/conf       generated nginx / php-fpm / mariadb configs
 *   files/data/logs       per-service log files
 *   files/data/tmp        temp files / sockets / pid files
 *   files/data/home       HOME for the runtime
 */
class EnginePaths(context: Context) {
    val filesDir: File = context.filesDir
    val nativeLibDir: File = context.applicationInfo.nativeLibraryDir?.let(::File) ?: File("/nonexistent")
    val toolsDir = File(filesDir, "tools")
    val rootfsDir = File(filesDir, "rootfs")
    val stagingDir = File(filesDir, "rootfs.next")
    val previousDir = File(filesDir, "rootfs.prev")
    val downloadsDir = File(filesDir, "downloads")
    val dataDir = File(filesDir, "data")
    val sitesDir = File(dataDir, "sites")
    val confDir = File(dataDir, "conf")
    val logsDir = File(dataDir, "logs")
    val mysqlDir = File(dataDir, "mysql")
    val tmpDir = File(dataDir, "tmp")
    val homeDir = File(dataDir, "home")
    val installMetaFile = File(rootfsDir, ".glassweb-install.json")
    val integrityFile = File(rootfsDir, ".glassweb-integrity.json")

    fun ensureDataDirs() {
        for (dir in listOf(downloadsDir, dataDir, sitesDir, confDir, logsDir, mysqlDir, tmpDir, homeDir, toolsDir)) {
            dir.mkdirs()
        }
    }

    /** Creates/refreshes the busybox applet and tool symlinks in files/tools. */
    fun ensureToolsDir(): Int = RuntimeLinks.ensureToolsDir(toolsDir, nativeLibDir)

    /** Creates rootfs/bin/<tool> symlinks to nativeLibraryDir so scripts find mariadbd & friends. */
    fun ensureRootfsBinLinks(): Int = RuntimeLinks.ensureRootfsBinLinks(rootfsDir, nativeLibDir)

    fun nginxConfFile() = File(confDir, "nginx.conf")
    fun apacheConfFile() = File(confDir, "httpd.conf")
    fun phpFpmConfFile() = File(confDir, "php-fpm.conf")
    fun phpIniFile() = File(confDir, "php.ini")
    fun myCnfFile() = File(confDir, "my.cnf")
    fun mysqlSocketFile() = File(tmpDir, "mysql.sock")
    fun serviceLogFile(id: String) = File(logsDir, "service-$id.log")
}
