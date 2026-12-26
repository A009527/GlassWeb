package com.glassweb.app.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.Socket
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class EngineLogicTest {
    @get:Rule
    val temp = TemporaryFolder()

    // ------------------------------------------------------------- manifest

    private fun validManifest(): String = """
        {
          "version": "1.0.0",
          "arch": "arm64-v8a",
          "criticalFiles": ["bin/nginx", "bin/php-fpm"],
          "components": [
            {"id":"nginx","name":"Nginx","version":"1.27.0","url":"https://example.com/nginx.tar.gz",
             "sha256":"${"a".repeat(64)}","size":100,"filename":"nginx.tar.gz"},
            {"id":"php","name":"PHP-FPM","version":"8.4.0","url":"https://example.com/php.tar.gz",
             "sha256":"${"b".repeat(64)}","size":200}
          ]
        }
    """.trimIndent()

    @Test
    fun manifestParsesValidJson() {
        val manifest = ManifestCodec.parse(validManifest())
        assertEquals("1.0.0", manifest.version)
        assertEquals("arm64-v8a", manifest.arch)
        assertEquals(2, manifest.components.size)
        assertEquals("nginx.tar.gz", manifest.components[0].filename)
        assertEquals("php.tar.gz", manifest.components[1].filename) // derived from URL
        assertEquals(300L, manifest.totalSize)
        assertEquals(listOf("bin/nginx", "bin/php-fpm"), manifest.criticalFiles)
    }

    @Test
    fun manifestRejectsBrokenInput() {
        assertThrows(ManifestException::class.java) { ManifestCodec.parse("not json") }

        val missingVersion = validManifest().replace("\"version\": \"1.0.0\",", "")
        assertThrows(ManifestException::class.java) { ManifestCodec.parse(missingVersion) }

        val missingArch = validManifest().replace("\"arch\": \"arm64-v8a\",", "")
        assertThrows(ManifestException::class.java) { ManifestCodec.parse(missingArch) }

        val emptyComponents = validManifest()
            .replace(Regex("\"components\": \\[.*]", RegexOption.DOT_MATCHES_ALL), "\"components\": []")
        assertThrows(ManifestException::class.java) { ManifestCodec.parse(emptyComponents) }

        val badSha = validManifest().replace("a".repeat(64), "zz")
        assertThrows(ManifestException::class.java) { ManifestCodec.parse(badSha) }

        val badUrl = validManifest().replace("https://example.com/nginx.tar.gz", "file:///etc/passwd")
        assertThrows(ManifestException::class.java) { ManifestCodec.parse(badUrl) }

        val badFilename = validManifest().replace("\"filename\":\"nginx.tar.gz\"", "\"filename\":\"../evil\"")
        assertThrows(ManifestException::class.java) { ManifestCodec.parse(badFilename) }

        val duplicateIds = validManifest().replace("\"id\":\"php\"", "\"id\":\"nginx\"")
        assertThrows(ManifestException::class.java) { ManifestCodec.parse(duplicateIds) }
    }

    @Test
    fun archMatcherHandlesAliases() {
        val arm64 = listOf("arm64-v8a", "armeabi-v7a")
        assertTrue(ArchMatcher.matches("arm64-v8a", arm64))
        assertTrue(ArchMatcher.matches("arm64", arm64))
        assertTrue(ArchMatcher.matches("aarch64", arm64))
        assertTrue(ArchMatcher.matches("armeabi-v7a", arm64))
        assertTrue(ArchMatcher.matches("arm", arm64))
        assertFalse(ArchMatcher.matches("x86_64", arm64))
        assertFalse(ArchMatcher.matches("x86", arm64))
        assertTrue(ArchMatcher.matches("x86_64", listOf("x86_64", "x86")))
        assertTrue(ArchMatcher.prefers64Bit(arm64))
        assertFalse(ArchMatcher.prefers64Bit(listOf("armeabi-v7a")))
    }

    // ------------------------------------------------------------- path guard

    @Test
    fun pathGuardKeepsPathsInsideRoot() {
        val root = temp.newFolder("sites")
        val resolved = PathGuard.resolve(root, "a/../b/index.php")
        assertEquals(File(root, "b/index.php").canonicalFile, resolved)

        assertThrows(SecurityException::class.java) {
            PathGuard.resolve(root, "../secret.txt")
        }
        assertThrows(SecurityException::class.java) {
            PathGuard.resolve(root, "a/../../secret.txt")
        }
        // Absolute-looking paths are treated as relative to the root, never as host paths.
        assertEquals(File(root, "etc/passwd").canonicalFile, PathGuard.resolve(root, "/etc/passwd"))
    }

    // ------------------------------------------------------------- settings

    @Test
    fun portValidation() {
        SettingsStore.validatePorts(8080, 8081, 9000, 3306)

        assertThrows(IllegalArgumentException::class.java) {
            SettingsStore.validatePorts(80, 8081, 9000, 3306)
        }
        assertThrows(IllegalArgumentException::class.java) {
            SettingsStore.validatePorts(8080, 8081, 70000, 3306)
        }
        assertThrows(IllegalArgumentException::class.java) {
            SettingsStore.validatePorts(8080, 8080, 9000, 3306)
        }
        assertThrows(IllegalArgumentException::class.java) {
            SettingsStore.validatePorts(8080, 8081, 9000, 9000)
        }
    }

    @Test
    fun proxyTargetValidation() {
        SettingsStore.validateProxyTarget("127.0.0.1:3000")
        SettingsStore.validateProxyTarget("localhost:8080")
        SettingsStore.validateProxyTarget("[::1]:5000")
        assertThrows(IllegalArgumentException::class.java) { SettingsStore.validateProxyTarget("no-port") }
        assertThrows(IllegalArgumentException::class.java) { SettingsStore.validateProxyTarget("127.0.0.1:99999") }
    }

    @Test
    fun generatedPasswordIsAlphanumericAndLongEnough() {
        val password = SettingsStore.generatePassword()
        assertEquals(20, password.length)
        assertTrue(password.all { it.isLetterOrDigit() })
        assertFalse(password == SettingsStore.generatePassword())
    }

    // ------------------------------------------------------ config generation

    @Test
    fun nginxConfReflectsPortsAndListenAddress() {
        val rootfs = File("/data/rootfs")
        val sites = File("/data/sites")
        val tmp = File("/data/tmp")
        val logs = File("/data/logs")

        val local = ConfigGenerator.nginxConf(rootfs, sites, tmp, logs, 8080, 9000, lanEnabled = false)
        assertTrue(local.contains("listen 127.0.0.1:8080;"))
        assertTrue(local.contains("fastcgi_pass 127.0.0.1:9000;"))
        assertTrue(local.contains("root /data/sites;"))
        assertFalse(local.contains("0.0.0.0"))

        val lan = ConfigGenerator.nginxConf(rootfs, sites, tmp, logs, 8081, 9001, lanEnabled = true)
        assertTrue(lan.contains("listen 0.0.0.0:8081;"))
        assertTrue(lan.contains("fastcgi_pass 127.0.0.1:9001;"))
    }

    @Test
    fun nginxConfIncludesExtraSitesAndProxyRoutes() {
        val rootfs = File("/data/rootfs")
        val sites = listOf(
            Site("site-1", "Blog", "blog", 8082, "nginx"),
            Site("site-2", "Shop", "shop", 8083, "apache"),
        )
        val routes = listOf(ProxyRoute("route-1", 8090, "127.0.0.1:3000"))
        val conf = ConfigGenerator.nginxConf(
            rootfs, File("/data/sites"), File("/data/tmp"), File("/data/logs"),
            8080, 9000, lanEnabled = false, sites = sites, proxyRoutes = routes,
        )
        assertTrue(conf.contains("# site: 默认站点"))
        assertTrue(conf.contains("listen 127.0.0.1:8082;"))
        assertTrue(conf.contains("root /data/sites/blog;"))
        // Apache-engine sites must not appear in the nginx config.
        assertFalse(conf.contains("127.0.0.1:8083"))
        assertTrue(conf.contains("proxy_pass http://127.0.0.1:3000;"))
        assertTrue(conf.contains("listen 127.0.0.1:8090;"))
    }

    @Test
    fun apacheConfIncludesVhostsAndPhpProxy() {
        val rootfs = File("/data/rootfs")
        val modules = temp.newFolder("modules")
        for (name in listOf("mpm_worker", "unixd", "authz_core", "mime", "proxy", "proxy_fcgi")) {
            File(modules, "libmod_$name.so").writeText("x")
        }
        val sites = listOf(
            Site("site-3", "Shop", "shop", 8083, "apache"),
            Site("site-4", "Blog", "blog", 8082, "nginx"),
        )
        val conf = ConfigGenerator.apacheConf(
            rootfs, File("/data/sites"), File("/data/tmp"), File("/data/logs"), modules,
            8081, 9000, lanEnabled = false, sites = sites,
        )
        assertTrue(conf.contains("LoadModule mpm_worker_module \"${modules.absolutePath}/libmod_mpm_worker.so\""))
        assertTrue(conf.contains("LoadModule proxy_fcgi_module"))
        assertFalse(conf.contains("libmod_headers"))
        assertTrue(conf.contains("Listen 127.0.0.1:8081"))
        assertTrue(conf.contains("Listen 127.0.0.1:8083"))
        assertFalse(conf.contains("Listen 127.0.0.1:8082"))
        assertTrue(conf.contains("DocumentRoot \"/data/sites\""))
        assertTrue(conf.contains("DocumentRoot \"/data/sites/shop\""))
        assertTrue(conf.contains("SetHandler \"proxy:fcgi://127.0.0.1:9000\""))
        assertTrue(conf.contains("VirtualHost *:8083"))
        assertTrue(conf.contains("TypesConfig /dev/null"))
    }

    @Test
    fun phpAndMysqlConfigsContainExpectedDirectives() {
        val rootfs = File("/data/rootfs")
        val fpm = ConfigGenerator.phpFpmConf(rootfs, File("/data/tmp"), File("/data/logs"), 9000)
        assertTrue(fpm.contains("listen = 127.0.0.1:9000"))
        assertTrue(fpm.contains("daemonize = no"))
        assertTrue(fpm.contains("clear_env = no"))

        val ini = ConfigGenerator.phpIni(rootfs, File("/data/tmp"), File("/data/logs"))
        assertTrue(ini.contains("extension_dir ="))
        assertTrue(ini.contains("error_log = /data/logs/php-error.log"))
        // Termux PHP hard-codes $PREFIX/tmp for opcache; php-fpm does not start without this.
        assertTrue(ini.contains("opcache.lockfile_path = \"/data/tmp\""))

        val nativeDir = temp.newFolder("native-lib")
        val iniWithNative = ConfigGenerator.phpIni(rootfs, File("/data/tmp"), File("/data/logs"), nativeDir)
        assertTrue(iniWithNative.contains("extension_dir = \"${nativeDir.absolutePath}\""))

        val my = ConfigGenerator.myCnf(rootfs, File("/data/mysql"), File("/data/tmp"), 3306)
        assertTrue(my.contains("datadir = /data/mysql"))
        assertTrue(my.contains("bind-address = 127.0.0.1"))
        assertTrue(my.contains("innodb_use_native_aio = 0"))
        assertTrue(my.contains("port = 3306"))
        assertFalse(my.contains("plugin-dir ="))

        val myWithPlugins = ConfigGenerator.myCnf(rootfs, File("/data/mysql"), File("/data/tmp"), 3306, nativeDir)
        assertTrue(myWithPlugins.contains("plugin-dir = ${nativeDir.absolutePath}"))

        val sample = ConfigGenerator.sampleIndexPhp()
        assertTrue(sample.contains("mysqli_connect"))
        assertTrue(sample.contains("MYSQLI_REPORT_OFF"))
        assertTrue(sample.contains("GLASSWEB_DB_PASS"))
        // The demo page must adapt to narrow screens / large system fonts and carry a marker
        // so ensureSampleSite() can refresh older built-in copies.
        assertTrue(sample.contains("glassweb:builtin-sample v2"))
        assertTrue(sample.contains("viewport-fit=cover"))
        assertTrue(sample.contains("overflow-wrap: anywhere"))
        assertTrue(sample.contains("max-width: 520px"))
    }

    // ---------------------------------------------------------- runtime links

    @Test
    fun toolsDirExposesBusyboxAppletsAndTools() {
        val nativeDir = temp.newFolder("native")
        File(nativeDir, "libbusybox.so").writeText("busybox")
        File(nativeDir, "libmariadb.so").writeText("client")
        File(nativeDir, "libnginx.so").writeText("nginx")
        val toolsDir = File(temp.root, "tools")

        RuntimeLinks.ensureToolsDir(toolsDir, nativeDir)

        val sh = File(toolsDir, "sh")
        assertTrue(java.nio.file.Files.isSymbolicLink(sh.toPath()))
        assertEquals(File(nativeDir, "libbusybox.so").toPath(), java.nio.file.Files.readSymbolicLink(sh.toPath()))
        assertEquals(File(nativeDir, "libmariadb.so").toPath(), java.nio.file.Files.readSymbolicLink(File(toolsDir, "mariadb").toPath()))
        assertEquals(File(nativeDir, "libnginx.so").toPath(), java.nio.file.Files.readSymbolicLink(File(toolsDir, "nginx").toPath()))
        // A tool whose jniLibs binary is absent is simply not linked.
        assertFalse(File(toolsDir, "mariadbd").exists())
    }

    @Test
    fun toolsDirIsIdempotentAndReplacesStaleLinks() {
        val nativeDir = temp.newFolder("native2")
        File(nativeDir, "libbusybox.so").writeText("busybox")
        val toolsDir = File(temp.root, "tools2")
        toolsDir.mkdirs()
        val sh = File(toolsDir, "sh")
        // Pre-existing stale link pointing somewhere else must be repointed.
        java.nio.file.Files.createSymbolicLink(sh.toPath(), File("/nonexistent/old").toPath())
        // A real file with an applet name must never be overwritten.
        File(toolsDir, "cat").writeText("keep me")

        RuntimeLinks.ensureToolsDir(toolsDir, nativeDir)
        RuntimeLinks.ensureToolsDir(toolsDir, nativeDir)

        assertEquals(File(nativeDir, "libbusybox.so").toPath(), java.nio.file.Files.readSymbolicLink(sh.toPath()))
        assertEquals("keep me", File(toolsDir, "cat").readText())
    }

    @Test
    fun rootfsBinLinksPointAtNativeBinariesAndKeepRealFiles() {
        val nativeDir = temp.newFolder("native3")
        File(nativeDir, "libmariadbd.so").writeText("server")
        File(nativeDir, "libmariadb.so").writeText("client")
        val rootfs = temp.newFolder("rootfs3")
        val bin = File(rootfs, "bin")
        bin.mkdirs()
        // Legacy real binary from a targetSdk 28 rootfs package.
        File(bin, "mariadbd").writeText("legacy")

        RuntimeLinks.ensureRootfsBinLinks(rootfs, nativeDir)

        assertEquals("legacy", File(bin, "mariadbd").readText())
        assertEquals(File(nativeDir, "libmariadb.so").toPath(), java.nio.file.Files.readSymbolicLink(File(bin, "mariadb").toPath()))
    }

    // ------------------------------------------------------------- proc utils

    @Test
    fun procParsersHandleNamesWithSpacesAndParens() {
        val stat = "1234 (nginx worker) S 1000 1234 1234 0 -1 4194560 100 0 0 0 12 34 0 0 20 0 1 0 100 0"
        assertEquals(1000, ProcUtils.parsePpid(stat))
        assertEquals(46L, ProcUtils.parseCpuTicks(stat))
        assertEquals(0, ProcUtils.parsePpid("garbage"))
        assertEquals(0L, ProcUtils.parseCpuTicks(""))

        val status = "Name:\tnginx\nState:\tS (sleeping)\nVmRSS:\t  2048 kB\nThreads:\t1\n"
        assertEquals(2048L, ProcUtils.parseRssKb(status))
        assertEquals(0L, ProcUtils.parseRssKb("Name:\tx"))
    }

    // ------------------------------------------------------------ db bootstrap

    @Test
    fun bootstrapSqlAlwaysResetsIpv4AndIpv6RootPasswords() {
        val sql = RootfsManager.bootstrapSql("s3cret")
        assertTrue(sql.contains("ALTER USER 'root'@'localhost' IDENTIFIED BY 's3cret';"))
        // Termux ships root@127.0.0.1 and root@::1 with empty passwords: CREATE IF NOT EXISTS
        // alone would keep them empty, so an ALTER must follow for both hosts.
        for (host in listOf("127.0.0.1", "::1")) {
            val create = sql.indexOf("CREATE USER IF NOT EXISTS 'root'@'$host' IDENTIFIED BY 's3cret';")
            val alter = sql.indexOf("ALTER USER 'root'@'$host' IDENTIFIED BY 's3cret';")
            assertTrue("missing CREATE for $host", create >= 0)
            assertTrue("missing ALTER for $host", alter > create)
            assertTrue(sql.contains("GRANT ALL PRIVILEGES ON *.* TO 'root'@'$host' WITH GRANT OPTION;"))
        }
        assertTrue(sql.contains("CREATE DATABASE IF NOT EXISTS app CHARACTER SET utf8mb4"))
        assertTrue(sql.endsWith("FLUSH PRIVILEGES;"))
    }

    // ------------------------------------------------------------- port check

    @Test
    fun portCheckDetectsListeningSocketButIgnoresTimeWait() {
        val socket = java.net.ServerSocket()
        socket.reuseAddress = true
        socket.bind(java.net.InetSocketAddress("127.0.0.1", 0))
        val port = socket.localPort
        try {
            assertFalse(ProcUtils.isPortAvailable(port, "127.0.0.1"))
        } finally {
            socket.close()
        }
        // After the listener is closed the port must be reusable immediately, even if
        // connections from it linger in TIME_WAIT (SO_REUSEADDR, as the real servers use).
        assertTrue(ProcUtils.isPortAvailable(port, "127.0.0.1"))
        assertFalse(ProcUtils.isPortAvailable(0, "127.0.0.1"))
        assertFalse(ProcUtils.isPortAvailable(70000, "127.0.0.1"))
    }

    // -------------------------------------------------------------------- ftp

    @Test
    fun ftpServerHandlesLoginAndFileOperations() {
        val root = temp.newFolder("ftp-root")
        val server = FtpServer()
        server.start("127.0.0.1", 0, "user1", "pass1", root)
        try {
            Socket("127.0.0.1", server.boundPort).use { sock ->
                val reader = sock.getInputStream().bufferedReader()
                val writer = sock.getOutputStream().bufferedWriter()
                fun send(cmd: String): String {
                    writer.write(cmd + "\r\n")
                    writer.flush()
                    return reader.readLine() ?: ""
                }
                fun pasvPort(reply: String): Int {
                    val m = Regex("\\((\\d+),(\\d+),(\\d+),(\\d+),(\\d+),(\\d+)\\)").find(reply)
                        ?: error("no PASV reply: $reply")
                    return m.groupValues[5].toInt() * 256 + m.groupValues[6].toInt()
                }
                assertTrue(reader.readLine()!!.startsWith("220"))
                assertTrue(send("USER user1").startsWith("331"))
                assertTrue(send("PASS wrong").startsWith("530"))
                assertTrue(send("USER user1").startsWith("331"))
                assertTrue(send("PASS pass1").startsWith("230"))
                assertTrue(send("PWD").startsWith("257 \"/\""))
                assertTrue(send("MKD docs").startsWith("257"))

                // upload
                Socket("127.0.0.1", pasvPort(send("PASV"))).use { data ->
                    writer.write("STOR docs/hello.txt\r\n")
                    writer.flush()
                    assertTrue(reader.readLine()!!.startsWith("150"))
                    data.getOutputStream().write("hello ftp".toByteArray())
                    data.getOutputStream().flush()
                }
                assertTrue(reader.readLine()!!.startsWith("226"))
                assertEquals("hello ftp", File(root, "docs/hello.txt").readText())
                assertTrue(send("SIZE /docs/hello.txt").startsWith("213 9"))

                // download via EPSV
                val epsv = send("EPSV")
                val epsvPort = Regex("\\|\\|\\|(\\d+)\\|").find(epsv)!!.groupValues[1].toInt()
                Socket("127.0.0.1", epsvPort).use { data ->
                    writer.write("RETR /docs/hello.txt\r\n")
                    writer.flush()
                    assertTrue(reader.readLine()!!.startsWith("150"))
                    assertEquals("hello ftp", data.getInputStream().readBytes().toString(Charsets.UTF_8))
                }
                assertTrue(reader.readLine()!!.startsWith("226"))

                // directory listing
                Socket("127.0.0.1", pasvPort(send("PASV"))).use { data ->
                    writer.write("LIST\r\n")
                    writer.flush()
                    assertTrue(reader.readLine()!!.startsWith("150"))
                    val listing = data.getInputStream().readBytes().toString(Charsets.UTF_8)
                    assertTrue(listing.contains("docs"))
                }
                assertTrue(reader.readLine()!!.startsWith("226"))

                // rename + delete; path traversal attempts stay inside the root
                assertTrue(send("RNFR docs/hello.txt").startsWith("350"))
                assertTrue(send("RNTO docs/renamed.txt").startsWith("250"))
                assertTrue(File(root, "docs/renamed.txt").isFile)
                assertTrue(send("DELE docs/renamed.txt").startsWith("250"))
                assertTrue(send("RMD docs").startsWith("250"))
                // ".." is clamped at the root, so this targets <root>/etc (missing) instead of /etc
                assertTrue(send("CWD ../../etc").startsWith("550"))
                assertTrue(send("PWD").contains("\"/\""))
                assertTrue(send("QUIT").startsWith("221"))
            }
        } finally {
            server.stop()
        }
    }

    // ----------------------------------------------------------- archive utils

    private fun paxRecord(key: String, value: String): ByteArray {
        val body = "$key=$value\n"
        var length = body.length + 2
        while (length != length.toString().length + 1 + body.length) {
            length = length.toString().length + 1 + body.length
        }
        return "$length $body".toByteArray(Charsets.UTF_8)
    }

    @Test
    fun paxPathIsParsed() {
        val record = paxRecord("path", "very/long/path/file.php")
        assertEquals("very/long/path/file.php", ArchiveExtractor.parsePaxPath(record))
        assertEquals(null, ArchiveExtractor.parsePaxPath("garbage".toByteArray()))
    }

    @Test
    fun zipExtractionSetsExecutableAndRejectsTraversal() {
        val zip = temp.newFile("pkg.zip")
        ZipOutputStream(zip.outputStream()).use { out ->
            out.putNextEntry(ZipEntry("bin/nginx"))
            out.write("#!/bin/sh\necho hi\n".toByteArray())
            out.closeEntry()
            out.putNextEntry(ZipEntry("www/index.php"))
            out.write("<?php echo 1;".toByteArray())
            out.closeEntry()
        }
        val dest = temp.newFolder("out1")
        ArchiveExtractor.extract(zip, dest)
        val binary = File(dest, "bin/nginx")
        assertTrue(binary.isFile)
        assertEquals("#!/bin/sh\necho hi\n", binary.readText())
        assertTrue(binary.canExecute())
        assertFalse(File(dest, "www/index.php").canExecute())

        val evilZip = temp.newFile("evil.zip")
        ZipOutputStream(evilZip.outputStream()).use { out ->
            out.putNextEntry(ZipEntry("../evil.txt"))
            out.write("boom".toByteArray())
            out.closeEntry()
        }
        assertThrows(SecurityException::class.java) {
            ArchiveExtractor.extract(evilZip, temp.newFolder("out2"))
        }
    }

    private fun tarEntry(name: String, content: String, mode: String): ByteArray {
        val data = content.toByteArray()
        val header = ByteArray(512)
        fun put(offset: Int, text: String) {
            val bytes = text.toByteArray(Charsets.US_ASCII)
            System.arraycopy(bytes, 0, header, offset, bytes.size)
        }
        put(0, name)
        put(100, mode.padEnd(7, '0') + "\u0000")
        put(108, "0000000\u0000")
        put(116, "0000000\u0000")
        put(124, data.size.toString(8).padStart(11, '0') + "\u0000")
        put(136, "00000000000\u0000")
        header[156] = '0'.code.toByte()
        put(257, "ustar\u0000")
        put(263, "00")
        var sum = 0
        for (b in header) sum += (b.toInt() and 0xff)
        put(148, sum.toString(8).padStart(6, '0') + "\u0000 ")
        val out = ByteArrayOutputStream()
        out.write(header)
        out.write(data)
        val pad = (512 - data.size % 512) % 512
        out.write(ByteArray(pad))
        return out.toByteArray()
    }

    @Test
    fun tarExtractionWritesFilesAndMarksBinariesExecutable() {
        val tar = temp.newFile("pkg.tar")
        val bytes = ByteArrayOutputStream()
        bytes.write(tarEntry("bin/php-fpm", "elf-bytes", "0000755"))
        bytes.write(tarEntry("etc/php.ini", "memory_limit=128M\n", "0000644"))
        bytes.write(ByteArray(1024)) // end-of-archive marker
        tar.writeBytes(bytes.toByteArray())

        val dest = temp.newFolder("out-tar")
        ArchiveExtractor.extract(tar, dest)

        val binary = File(dest, "bin/php-fpm")
        assertEquals("elf-bytes", binary.readText())
        assertTrue(binary.canExecute())

        val ini = File(dest, "etc/php.ini")
        assertEquals("memory_limit=128M\n", ini.readText())
        assertFalse(ini.canExecute())
    }
}
