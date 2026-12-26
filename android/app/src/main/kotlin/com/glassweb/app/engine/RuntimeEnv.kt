package com.glassweb.app.engine

import java.io.File

/** Environment shared by every process started out of the rootfs. */
object RuntimeEnv {
    fun build(
        paths: EnginePaths,
        settings: SettingsStore,
        rootfsDir: File = paths.rootfsDir,
    ): Map<String, String> {
        val root = rootfsDir.absolutePath
        val native = paths.nativeLibDir.absolutePath
        val tools = paths.toolsDir.absolutePath
        // nativeLibraryDir goes first: all jniLibs dependencies are flat next to the binaries.
        val libraryDirs = (
            listOf(native) + listOf("lib", "lib64", "usr/lib", "usr/lib64")
                .map { File(rootfsDir, it) }
                .filter { it.isDirectory }
                .map { it.absolutePath }
            ).joinToString(":")
        return mapOf(
            "PATH" to "$root/bin:$tools:$native:/system/bin:/system/xbin",
            "LD_LIBRARY_PATH" to libraryDirs,
            "TMPDIR" to paths.tmpDir.absolutePath,
            "HOME" to paths.homeDir.absolutePath,
            "PREFIX" to root,
            "LANG" to "C.UTF-8",
            "GLASSWEB_DB_HOST" to "127.0.0.1",
            "GLASSWEB_DB_PORT" to settings.mysqlPort.toString(),
            "GLASSWEB_DB_USER" to "root",
            "GLASSWEB_DB_PASS" to settings.mysqlRootPassword,
        )
    }

    /** First existing executable among [candidates] (relative to [rootfsDir]). */
    fun resolveBinary(rootfsDir: File, vararg candidates: String): File? {
        for (candidate in candidates) {
            val file = File(rootfsDir, candidate)
            if (file.isFile) {
                if (!file.canExecute()) file.setExecutable(true, false)
                return file
            }
        }
        return null
    }

    /**
     * Resolves a service binary: jniLibs first (`<nativeLibraryDir>/<nativeName>`), then the
     * legacy rootfs layout (`rootfs/bin/...`, used with the targetSdk 28 compatibility build).
     */
    fun resolveExecutable(paths: EnginePaths, nativeName: String, vararg legacyCandidates: String): File? {
        val native = File(paths.nativeLibDir, nativeName)
        if (native.isFile) {
            if (!native.canExecute()) native.setExecutable(true, false)
            return native
        }
        return resolveBinary(paths.rootfsDir, *legacyCandidates)
    }

    /**
     * Shell command prefix for running scripts / `-c` commands: BusyBox `sh` symlink when
     * available, otherwise the legacy rootfs shell or the system shell.
     */
    fun shellCommand(paths: EnginePaths): List<String> {
        val busyboxSh = File(paths.toolsDir, "sh")
        if (busyboxSh.exists()) return listOf(busyboxSh.absolutePath)
        resolveBinary(paths.rootfsDir, "bin/bash")?.let { return listOf(it.absolutePath) }
        resolveBinary(paths.rootfsDir, "bin/sh")?.let { return listOf(it.absolutePath) }
        resolveBinary(paths.rootfsDir, "bin/busybox")?.let { return listOf(it.absolutePath, "sh") }
        return listOf("/system/bin/sh")
    }
}
