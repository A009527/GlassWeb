package com.glassweb.app.engine

import android.content.Context

/** Bundles all engine components; one instance lives for the app process lifetime. */
class ServerEngine(context: Context) {
    val paths = EnginePaths(context)
    val settings = SettingsStore(context)
    val logBus = LogBus(paths.logsDir)
    val rootfs = RootfsManager(context, paths, settings, logBus)
    val ftpServer = FtpServer { line -> logBus.append("ftp", line) }
    val processManager = ProcessManager(context, paths, settings, logBus, rootfs, ftpServer)
    val terminal = TerminalRunner(paths, settings)
    val files = FileManager(context, paths)
    val aux = AuxTools(context, paths, settings, logBus)
}

/** Lets the foreground service and broadcast receiver reach the engine. */
object EngineHolder {
    @Volatile
    var engine: ServerEngine? = null
}
