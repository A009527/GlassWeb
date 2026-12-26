package com.glassweb.app.engine

import java.io.BufferedReader
import java.io.File
import java.io.IOException
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.io.PrintWriter
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// SimpleDateFormat is not thread-safe, so each session thread gets its own formatter
// instead of constructing one for every listed file / MDTM command.
private val LIST_DATE_FORMAT = ThreadLocal.withInitial {
    SimpleDateFormat("MMM dd HH:mm", Locale.US)
}
private val STAMP_DATE_FORMAT = ThreadLocal.withInitial {
    SimpleDateFormat("yyyyMMddHHmmss", Locale.US)
}

/**
 * Small passive-mode FTP server that exposes the site document root to
 * standard FTP clients (user/password login, list, upload, download, rename,
 * mkdir, delete). No Android dependencies, so it runs in JVM unit tests too.
 */
class FtpServer(
    private val onLog: ((String) -> Unit)? = null,
) {
    private var serverSocket: ServerSocket? = null
    private var acceptThread: Thread? = null

    @Volatile
    private var running = false

    /** Control sockets of connected clients, closed when the server stops. */
    private val sessions: MutableSet<Socket> = java.util.Collections.synchronizedSet(HashSet())

    /** Actual bound port after [start] (useful when starting on port 0 in tests). */
    @Volatile
    var boundPort: Int = 0
        private set

    private var root: File = File(".")
    private var user: String = "glassweb"
    private var password: String = ""

    fun isRunning(): Boolean = running

    @Synchronized
    fun start(host: String, port: Int, user: String, password: String, rootDir: File) {
        if (running) return
        this.user = user
        this.password = password
        this.root = rootDir.canonicalFile
        root.mkdirs()
        val socket = ServerSocket()
        socket.reuseAddress = true
        socket.bind(InetSocketAddress(host, port))
        serverSocket = socket
        boundPort = socket.localPort
        running = true
        acceptThread = Thread({ acceptLoop(socket) }, "glassweb-ftp").apply {
            isDaemon = true
            start()
        }
    }

    @Synchronized
    fun stop() {
        running = false
        try {
            serverSocket?.close()
        } catch (_: IOException) {
        }
        serverSocket = null
        // Existing clients must not keep transferring after the service is stopped.
        synchronized(sessions) {
            for (socket in sessions) {
                try {
                    socket.close()
                } catch (_: IOException) {
                }
            }
            sessions.clear()
        }
    }

    private fun acceptLoop(socket: ServerSocket) {
        while (running) {
            val client = try {
                socket.accept()
            } catch (_: IOException) {
                break
            }
            sessions.add(client)
            Thread({
                try {
                    Session(client).run()
                } finally {
                    sessions.remove(client)
                }
            }, "glassweb-ftp-conn").apply {
                isDaemon = true
                start()
            }
        }
    }

    private inner class Session(private val control: Socket) {
        private val reader = BufferedReader(InputStreamReader(control.getInputStream(), Charsets.UTF_8))
        private val writer = PrintWriter(OutputStreamWriter(control.getOutputStream(), Charsets.UTF_8), true)
        private var cwd = ""
        private var loggedIn = false
        private var pendingUser = ""
        private var passive: ServerSocket? = null
        private var renameFrom: File? = null

        fun run() {
            try {
                reply("220 GlassWeb FTP ready")
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) continue
                    val space = line.indexOf(' ')
                    val cmd = (if (space < 0) line else line.substring(0, space)).uppercase(Locale.US)
                    val arg = if (space < 0) "" else line.substring(space + 1)
                    val keepGoing = try {
                        handle(cmd, arg)
                    } catch (_: IOException) {
                        try {
                            reply("426 Transfer aborted")
                        } catch (_: IOException) {
                            false
                        }
                        true
                    } catch (_: Exception) {
                        try {
                            reply("550 Request failed")
                        } catch (_: IOException) {
                            false
                        }
                        true
                    }
                    if (!keepGoing) break
                }
            } catch (_: IOException) {
            } finally {
                closePassive()
                try {
                    control.close()
                } catch (_: IOException) {
                }
            }
        }

        private fun reply(text: String) {
            writer.print(text)
            writer.print("\r\n")
            writer.flush()
        }

        private fun closePassive() {
            try {
                passive?.close()
            } catch (_: IOException) {
            }
            passive = null
        }

        /** Normalizes an FTP path argument to a root-relative path ("" = root). */
        private fun relative(arg: String): String {
            val raw = arg.trim()
            val combined = if (raw.startsWith("/")) raw else if (cwd.isEmpty()) raw else "$cwd/$raw"
            val stack = ArrayDeque<String>()
            for (part in combined.split('/')) {
                when (part) {
                    "", "." -> {}
                    ".." -> if (stack.isNotEmpty()) stack.removeLast()
                    else -> stack.addLast(part)
                }
            }
            return stack.joinToString("/")
        }

        private fun resolve(arg: String): File {
            val rel = relative(arg)
            return PathGuard.resolve(root, rel)
        }

        private fun requireLogin(): Boolean {
            if (!loggedIn) reply("530 Please login with USER and PASS")
            return loggedIn
        }

        private fun openPassive(): ServerSocket? {
            closePassive()
            return try {
                val local = control.localAddress
                val socket = ServerSocket()
                socket.reuseAddress = true
                socket.bind(InetSocketAddress(local, 0))
                passive = socket
                socket
            } catch (_: IOException) {
                reply("425 Can't open data connection")
                null
            }
        }

        private fun withData(replyFirst: String, block: (Socket) -> Unit) {
            val pasv = passive
            if (pasv == null) {
                reply("425 Use PASV or EPSV first")
                return
            }
            reply(replyFirst)
            try {
                pasv.soTimeout = 15_000
                pasv.accept().use { data -> block(data) }
                reply("226 Transfer complete")
            } catch (e: IOException) {
                reply("426 Data connection error")
            } finally {
                closePassive()
            }
        }

        private fun listLine(file: File): String {
            val isDir = file.isDirectory
            val perms = if (isDir) "drwxr-xr-x" else "-rw-r--r--"
            val time = LIST_DATE_FORMAT.get()!!.format(Date(file.lastModified()))
            val size = if (isDir) 0L else file.length()
            return "$perms 1 ftp ftp $size $time ${file.name}"
        }

        private fun handle(cmd: String, arg: String): Boolean {
            when (cmd) {
                "USER" -> {
                    pendingUser = arg.trim()
                    loggedIn = false
                    reply("331 Password required for $pendingUser")
                }

                "PASS" -> {
                    if (pendingUser == user && arg == password) {
                        loggedIn = true
                        reply("230 Logged in")
                        onLog?.invoke("FTP 客户端已登录: ${control.inetAddress.hostAddress}")
                    } else {
                        reply("530 Login incorrect")
                    }
                }

                "QUIT" -> {
                    reply("221 Bye")
                    return false
                }

                "NOOP" -> reply("200 OK")
                "SYST" -> reply("215 UNIX Type: L8")
                "FEAT" -> reply("211-Features:\r\n UTF8\r\n PASV\r\n EPSV\r\n SIZE\r\n MDTM\r\n211 End")
                "OPTS" -> reply("200 OK")
                "CLNT" -> reply("200 OK")
                "TYPE" -> reply("200 Type set to ${arg.uppercase(Locale.US).ifEmpty { "I" }}")
                "MODE" -> reply("200 Mode set")
                "STRU" -> reply("200 Structure set")
                "ALLO" -> reply("202 Allocate not needed")
                "ABOR" -> {
                    closePassive()
                    reply("226 Abort successful")
                }

                "PORT" -> reply("502 Use passive mode (PASV/EPSV)")
                else -> {
                    if (!requireLogin()) return true
                    handleLoggedIn(cmd, arg)
                }
            }
            return true
        }

        private fun handleLoggedIn(cmd: String, arg: String) {
            when (cmd) {
                "PWD", "XPWD" -> reply("257 \"/$cwd\" is current directory")
                "CWD", "XCWD" -> {
                    val target = resolve(arg)
                    if (target.isDirectory) {
                        cwd = relative(arg)
                        reply("250 Directory changed to /$cwd")
                    } else {
                        reply("550 No such directory")
                    }
                }

                "CDUP", "XCUP" -> {
                    cwd = relative("..")
                    reply("250 Directory changed to /$cwd")
                }

                "PASV" -> {
                    val socket = openPassive() ?: return
                    val address = control.localAddress.address
                    val port = socket.localPort
                    val host = if (address.size == 4) {
                        address.joinToString(",") { (it.toInt() and 0xff).toString() }
                    } else {
                        "127,0,0,1"
                    }
                    reply("227 Entering Passive Mode ($host,${port shr 8},${port and 0xff})")
                }

                "EPSV" -> {
                    val socket = openPassive() ?: return
                    reply("229 Entering Extended Passive Mode (|||${socket.localPort}|)")
                }

                "LIST" -> {
                    val target = resolve(listArg(arg))
                    if (!target.exists()) {
                        reply("550 No such file or directory")
                        return
                    }
                    withData("150 Opening data connection") { data ->
                        val out = PrintWriter(OutputStreamWriter(data.getOutputStream(), Charsets.UTF_8), true)
                        val children: List<File> = if (target.isDirectory) {
                            target.listFiles()?.sortedBy { it.name.lowercase() } ?: emptyList()
                        } else {
                            listOf(target)
                        }
                        for (child in children) out.print(listLine(child) + "\r\n")
                        out.flush()
                    }
                }

                "NLST" -> {
                    val target = resolve(listArg(arg))
                    if (!target.exists()) {
                        reply("550 No such file or directory")
                        return
                    }
                    withData("150 Opening data connection") { data ->
                        val out = PrintWriter(OutputStreamWriter(data.getOutputStream(), Charsets.UTF_8), true)
                        if (target.isDirectory) {
                            target.listFiles()?.sortedBy { it.name.lowercase() }?.forEach { out.print(it.name + "\r\n") }
                        } else {
                            out.print(target.name + "\r\n")
                        }
                        out.flush()
                    }
                }

                "RETR" -> {
                    val target = resolve(arg)
                    if (!target.isFile) {
                        reply("550 File not found")
                        return
                    }
                    withData("150 Opening data connection (${target.length()} bytes)") { data ->
                        target.inputStream().use { input -> input.copyTo(data.getOutputStream(), 64 * 1024) }
                    }
                }

                "STOR" -> {
                    val target = resolve(arg)
                    if (target.isDirectory) {
                        reply("550 Is a directory")
                        return
                    }
                    target.parentFile?.mkdirs()
                    withData("150 Ready to receive data") { data ->
                        target.outputStream().use { output -> data.getInputStream().copyTo(output, 64 * 1024) }
                    }
                }

                "SIZE" -> {
                    val target = resolve(arg)
                    if (target.isFile) reply("213 ${target.length()}") else reply("550 File not found")
                }

                "MDTM" -> {
                    val target = resolve(arg)
                    if (target.isFile) {
                        val stamp = STAMP_DATE_FORMAT.get()!!.format(Date(target.lastModified()))
                        reply("213 $stamp")
                    } else {
                        reply("550 File not found")
                    }
                }

                "DELE" -> {
                    val target = resolve(arg)
                    if (target.isFile && target.delete()) reply("250 Deleted") else reply("550 Delete failed")
                }

                "MKD", "XMKD" -> {
                    val target = resolve(arg)
                    if (target.mkdirs() || target.isDirectory) {
                        reply("257 \"/${relative(arg)}\" created")
                    } else {
                        reply("550 Create directory failed")
                    }
                }

                "RMD", "XRMD" -> {
                    val target = resolve(arg)
                    if (target.isDirectory && target.delete()) reply("250 Removed") else reply("550 Remove failed")
                }

                "RNFR" -> {
                    val target = resolve(arg)
                    if (target.exists()) {
                        renameFrom = target
                        reply("350 Ready for RNTO")
                    } else {
                        reply("550 File not found")
                    }
                }

                "RNTO" -> {
                    val from = renameFrom
                    renameFrom = null
                    if (from == null) {
                        reply("503 Use RNFR first")
                        return
                    }
                    val to = resolve(arg)
                    to.parentFile?.mkdirs()
                    if (from.renameTo(to)) reply("250 Renamed") else reply("550 Rename failed")
                }

                else -> reply("502 Command not implemented")
            }
        }

        private fun listArg(arg: String): String {
            val tokens = arg.trim().split(' ').filter { it.isNotEmpty() && !it.startsWith("-") }
            return tokens.lastOrNull() ?: ""
        }
    }
}
