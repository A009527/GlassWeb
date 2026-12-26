package com.glassweb.app.engine

import java.io.File
import java.nio.file.Files

/**
 * Symlink helpers for the two things Android's nativeLibraryDir cannot express by itself:
 *
 * 1. BusyBox picks its applet from argv[0]. The file is named libbusybox.so, so we expose
 *    it through files/tools/<applet> (sh, cat, sed ...) symlinks.
 * 2. Some tools (mariadb client, php ...) also look at argv[0], and mariadb-install-db looks
 *    for $basedir/bin/mariadbd, so we link the real names in files/tools and rootfs/bin.
 *
 * Pure java.nio code so it can be unit tested on the JVM.
 */
object RuntimeLinks {
    /** BusyBox applets exposed in files/tools (basename = applet name). */
    val BUSYBOX_APPLETS = listOf(
        "sh", "ash", "cat", "cp", "mv", "rm", "mkdir", "rmdir", "chmod", "chown", "ln",
        "sleep", "sed", "grep", "awk", "basename", "dirname", "head", "tail", "tr", "date",
        "touch", "test", "[", "true", "false", "env", "echo", "id", "uname", "kill", "printf",
        "pwd", "ls", "readlink", "realpath", "sort", "uniq", "wc", "cut", "find", "xargs",
        "expr", "seq", "tee", "mktemp", "stat", "sync", "timeout", "nohup", "diff", "cmp",
        "install", "tar", "gzip", "gunzip", "which", "hostname", "du", "df",
    ).distinct()

    /** files/tools/<name> -> <nativeLibraryDir>/<jni file>. */
    val TOOL_LINKS = listOf(
        "nginx" to "libnginx.so",
        "php-fpm" to "libphp-fpm.so",
        "php" to "libphp.so",
        "mariadbd" to "libmariadbd.so",
        "mysqld" to "libmariadbd.so",
        "mariadb" to "libmariadb.so",
        "mysql" to "libmariadb.so",
        "my_print_defaults" to "libmy_print_defaults.so",
        "resolveip" to "libresolveip.so",
    )

    /** rootfs/bin/<name> -> <nativeLibraryDir>/<jni file> (expected by mariadb-install-db). */
    val ROOTFS_BIN_LINKS = listOf(
        "mariadbd" to "libmariadbd.so",
        "mysqld" to "libmariadbd.so",
        "mariadb" to "libmariadb.so",
        "mysql" to "libmariadb.so",
        "my_print_defaults" to "libmy_print_defaults.so",
        "resolveip" to "libresolveip.so",
    )

    fun ensureToolsDir(toolsDir: File, nativeLibDir: File): Int {
        var created = 0
        val busybox = File(nativeLibDir, "libbusybox.so")
        if (busybox.isFile) {
            toolsDir.mkdirs()
            for (applet in BUSYBOX_APPLETS) {
                if (symlink(File(toolsDir, applet), busybox)) created++
            }
        }
        for ((name, jniName) in TOOL_LINKS) {
            val target = File(nativeLibDir, jniName)
            if (!target.isFile) continue
            toolsDir.mkdirs()
            if (symlink(File(toolsDir, name), target)) created++
        }
        return created
    }

    fun ensureRootfsBinLinks(rootfsDir: File, nativeLibDir: File): Int {
        val binDir = File(rootfsDir, "bin")
        var created = 0
        for ((linkName, jniName) in ROOTFS_BIN_LINKS) {
            val target = File(nativeLibDir, jniName)
            if (!target.isFile) continue
            binDir.mkdirs()
            val link = File(binDir, linkName)
            // Never replace a real (legacy) binary from rootfs/bin with a symlink.
            if (link.exists() && !Files.isSymbolicLink(link.toPath())) continue
            if (symlink(link, target)) created++
        }
        return created
    }

    /**
     * Ensures [link] is a symlink to [target]. Returns true when the link exists afterwards
     * (including when it already pointed at the right place). Never overwrites a regular file.
     */
    fun symlink(link: File, target: File): Boolean {
        return try {
            val linkPath = link.toPath()
            if (Files.isSymbolicLink(linkPath)) {
                val current = Files.readSymbolicLink(linkPath)
                if (current == target.toPath()) return true
                Files.delete(linkPath)
            } else if (link.exists()) {
                return false
            }
            link.parentFile?.mkdirs()
            Files.createSymbolicLink(linkPath, target.toPath())
            true
        } catch (_: Exception) {
            false
        }
    }
}
