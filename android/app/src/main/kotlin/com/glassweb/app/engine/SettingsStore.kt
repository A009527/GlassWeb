package com.glassweb.app.engine

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom

class SettingsStore(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("glassweb_settings", Context.MODE_PRIVATE)

    var nginxPort: Int
        get() = prefs.getInt(KEY_NGINX_PORT, 8080)
        private set(value) = prefs.edit().putInt(KEY_NGINX_PORT, value).apply()

    var apachePort: Int
        get() = prefs.getInt(KEY_APACHE_PORT, 8081)
        private set(value) = prefs.edit().putInt(KEY_APACHE_PORT, value).apply()

    var phpPort: Int
        get() = prefs.getInt(KEY_PHP_PORT, 9000)
        private set(value) = prefs.edit().putInt(KEY_PHP_PORT, value).apply()

    var ftpPort: Int
        get() = prefs.getInt(KEY_FTP_PORT, 2121)
        private set(value) = prefs.edit().putInt(KEY_FTP_PORT, value).apply()

    var ftpUser: String
        get() = prefs.getString(KEY_FTP_USER, null) ?: "glassweb"
        private set(value) = prefs.edit().putString(KEY_FTP_USER, value).apply()

    /** Random FTP password, generated once per installation (like the DB password). */
    var ftpPassword: String
        get() {
            val existing = prefs.getString(KEY_FTP_PASSWORD, null)
            if (!existing.isNullOrEmpty()) return existing
            val generated = generatePassword(14)
            prefs.edit().putString(KEY_FTP_PASSWORD, generated).apply()
            return generated
        }
        private set(value) = prefs.edit().putString(KEY_FTP_PASSWORD, value).apply()

    var mysqlPort: Int
        get() = prefs.getInt(KEY_MYSQL_PORT, 3306)
        private set(value) = prefs.edit().putInt(KEY_MYSQL_PORT, value).apply()

    var lanEnabled: Boolean
        get() = prefs.getBoolean(KEY_LAN, false)
        private set(value) = prefs.edit().putBoolean(KEY_LAN, value).apply()

    var keepAwake: Boolean
        get() = prefs.getBoolean(KEY_KEEP_AWAKE, true)
        private set(value) = prefs.edit().putBoolean(KEY_KEEP_AWAKE, value).apply()

    var reducedMotion: Boolean
        get() = prefs.getBoolean(KEY_REDUCED_MOTION, false)
        private set(value) = prefs.edit().putBoolean(KEY_REDUCED_MOTION, value).apply()

    var themeMode: String
        get() = prefs.getString(KEY_THEME_MODE, "dark") ?: "dark"
        private set(value) = prefs.edit().putString(KEY_THEME_MODE, value).apply()

    var manifestUrl: String
        get() = prefs.getString(KEY_MANIFEST_URL, null) ?: DEFAULT_MANIFEST_URL
        private set(value) = prefs.edit().putString(KEY_MANIFEST_URL, value).apply()

    var noipHostname: String
        get() = prefs.getString(KEY_NOIP_HOST, "") ?: ""
        private set(value) = prefs.edit().putString(KEY_NOIP_HOST, value).apply()

    var noipUser: String
        get() = prefs.getString(KEY_NOIP_USER, "") ?: ""
        private set(value) = prefs.edit().putString(KEY_NOIP_USER, value).apply()

    var noipPassword: String
        get() = prefs.getString(KEY_NOIP_PASSWORD, "") ?: ""
        private set(value) = prefs.edit().putString(KEY_NOIP_PASSWORD, value).apply()

    /** Random root password for MariaDB, generated once per installation. */
    val mysqlRootPassword: String
        get() {
            val existing = prefs.getString(KEY_MYSQL_PASSWORD, null)
            if (!existing.isNullOrEmpty()) return existing
            val generated = generatePassword()
            prefs.edit().putString(KEY_MYSQL_PASSWORD, generated).apply()
            return generated
        }

    fun setMysqlRootPassword(value: String) {
        require(value.length >= 8) { "密码至少 8 位" }
        require(value.all { it.isLetterOrDigit() }) { "密码只能包含字母和数字" }
        prefs.edit().putString(KEY_MYSQL_PASSWORD, value).apply()
    }

    // ------------------------------------------------------------------ sites

    fun sites(): List<Site> = parseSites(prefs.getString(KEY_SITES, null))

    fun addSite(name: String, dir: String, port: Int, engine: String): Site {
        val cleanedName = name.trim()
        require(cleanedName.isNotEmpty()) { "网站名称不能为空" }
        val cleanedDir = dir.trim().trim('/')
        require(cleanedDir.matches(SITE_DIR_REGEX)) {
            "目录名只能包含字母、数字、点、下划线和短横线"
        }
        val cleanedEngine = engine.trim().lowercase()
        require(cleanedEngine == "nginx" || cleanedEngine == "apache") { "服务器类型必须是 nginx 或 apache" }
        require(port in 1024..65535) { "端口必须在 1024–65535 之间" }
        require(port !in reservedPorts()) { "端口 $port 已被服务、其他网站或端口路由占用" }
        require(sites().none { it.dir == cleanedDir }) { "目录 $cleanedDir 已被其他网站使用" }
        val site = Site(
            id = "site-${System.currentTimeMillis()}",
            name = cleanedName,
            dir = cleanedDir,
            port = port,
            engine = cleanedEngine,
        )
        saveSites(sites() + site)
        return site
    }

    fun removeSite(id: String): Boolean {
        val list = sites()
        val remaining = list.filterNot { it.id == id }
        if (remaining.size == list.size) return false
        saveSites(remaining)
        return true
    }

    // ----------------------------------------------------------- proxy routes

    fun proxyRoutes(): List<ProxyRoute> = parseRoutes(prefs.getString(KEY_PROXY_ROUTES, null))

    fun addProxyRoute(port: Int, target: String): ProxyRoute {
        require(port in 1024..65535) { "端口必须在 1024–65535 之间" }
        val cleaned = target.trim()
        validateProxyTarget(cleaned)
        require(port !in reservedPorts()) { "端口 $port 已被服务、网站或其他路由占用" }
        val route = ProxyRoute(id = "route-${System.currentTimeMillis()}", port = port, target = cleaned)
        saveRoutes(proxyRoutes() + route)
        return route
    }

    fun removeProxyRoute(id: String): Boolean {
        val list = proxyRoutes()
        val remaining = list.filterNot { it.id == id }
        if (remaining.size == list.size) return false
        saveRoutes(remaining)
        return true
    }

    // ------------------------------------------------------------------- maps

    fun toMap(): Map<String, Any?> = mapOf(
        "nginxPort" to nginxPort,
        "apachePort" to apachePort,
        "ftpPort" to ftpPort,
        "phpPort" to phpPort,
        "mysqlPort" to mysqlPort,
        "ftpUser" to ftpUser,
        "ftpPassword" to ftpPassword,
        "lanEnabled" to lanEnabled,
        "keepAwake" to keepAwake,
        "reducedMotion" to reducedMotion,
        "themeMode" to themeMode,
        "manifestUrl" to manifestUrl,
        "mysqlRootPassword" to mysqlRootPassword,
        "sites" to sites().map { it.toMap() },
        "proxyRoutes" to proxyRoutes().map { it.toMap() },
        "noipHostname" to noipHostname,
        "noipUser" to noipUser,
        "noipPassword" to noipPassword,
    )

    /** Validates and applies a partial update. Throws IllegalArgumentException on bad input. */
    fun update(values: Map<*, *>): Map<String, Any?> {
        val newNginx = values.intOrNull("nginxPort") ?: nginxPort
        val newApache = values.intOrNull("apachePort") ?: apachePort
        val newFtp = values.intOrNull("ftpPort") ?: ftpPort
        val newPhp = values.intOrNull("phpPort") ?: phpPort
        val newMysql = values.intOrNull("mysqlPort") ?: mysqlPort
        validatePorts(newNginx, newApache, newPhp, newMysql)
        require(newFtp in 1024..65535) { "FTP 端口必须在 1024–65535 之间" }
        val customPorts = sites().map { it.port }.toSet() + proxyRoutes().map { it.port }
        for ((name, port) in listOf(
            "Nginx" to newNginx,
            "Apache" to newApache,
            "FTP" to newFtp,
            "PHP-FPM" to newPhp,
            "MariaDB" to newMysql,
        )) {
            require(port !in customPorts) { "$name 端口 $port 已被网站或端口路由占用" }
        }
        require(newFtp != newNginx && newFtp != newApache && newFtp != newPhp && newFtp != newMysql) {
            "FTP 不能与其他服务使用同一端口"
        }
        values.stringOrNull("ftpUser")?.let {
            require(it.matches(FTP_USER_REGEX)) { "FTP 用户名只能包含字母、数字、点、下划线和短横线" }
        }
        values.stringOrNull("ftpPassword")?.let {
            require(it.length in 4..64) { "FTP 密码长度需为 4–64 位" }
        }
        values.stringOrNull("themeMode")?.let {
            require(it == "system" || it == "light" || it == "dark") { "未知的主题模式: $it" }
        }
        values.stringOrNull("manifestUrl")?.let {
            require(it.startsWith("http://") || it.startsWith("https://")) { "镜像地址必须以 http:// 或 https:// 开头" }
        }
        nginxPort = newNginx
        apachePort = newApache
        ftpPort = newFtp
        phpPort = newPhp
        mysqlPort = newMysql
        values.stringOrNull("ftpUser")?.let { ftpUser = it }
        values.stringOrNull("ftpPassword")?.let { ftpPassword = it }
        values.booleanOrNull("lanEnabled")?.let { lanEnabled = it }
        values.booleanOrNull("keepAwake")?.let { keepAwake = it }
        values.booleanOrNull("reducedMotion")?.let { reducedMotion = it }
        values.stringOrNull("themeMode")?.let { themeMode = it }
        values.stringOrNull("manifestUrl")?.let { manifestUrl = it }
        values.stringOrNull("noipHostname")?.let { noipHostname = it }
        values.stringOrNull("noipUser")?.let { noipUser = it }
        values.stringOrNull("noipPassword")?.let { noipPassword = it }
        return toMap()
    }

    private fun reservedPorts(): Set<Int> =
        setOf(nginxPort, apachePort, ftpPort, phpPort, mysqlPort) +
            sites().map { it.port } +
            proxyRoutes().map { it.port }

    private fun parseSites(raw: String?): List<Site> {
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { index ->
                array.optJSONObject(index)?.let(Site::fromJson)
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun saveSites(sites: List<Site>) {
        val array = JSONArray()
        for (site in sites) {
            array.put(
                JSONObject().apply {
                    put("id", site.id)
                    put("name", site.name)
                    put("dir", site.dir)
                    put("port", site.port)
                    put("engine", site.engine)
                },
            )
        }
        prefs.edit().putString(KEY_SITES, array.toString()).apply()
    }

    private fun parseRoutes(raw: String?): List<ProxyRoute> {
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { index ->
                array.optJSONObject(index)?.let(ProxyRoute::fromJson)
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun saveRoutes(routes: List<ProxyRoute>) {
        val array = JSONArray()
        for (route in routes) {
            array.put(
                JSONObject().apply {
                    put("id", route.id)
                    put("port", route.port)
                    put("target", route.target)
                },
            )
        }
        prefs.edit().putString(KEY_PROXY_ROUTES, array.toString()).apply()
    }

    private fun Map<*, *>.intOrNull(key: String): Int? = when (val v = this[key]) {
        null -> null
        is Int -> v
        is Long -> v.toInt()
        is String -> v.toIntOrNull() ?: throw IllegalArgumentException("$key 必须是数字")
        else -> throw IllegalArgumentException("$key 类型无效")
    }

    private fun Map<*, *>.booleanOrNull(key: String): Boolean? = when (val v = this[key]) {
        null -> null
        is Boolean -> v
        else -> throw IllegalArgumentException("$key 必须是布尔值")
    }

    private fun Map<*, *>.stringOrNull(key: String): String? = when (val v = this[key]) {
        null -> null
        is String -> v.trim()
        else -> throw IllegalArgumentException("$key 必须是字符串")
    }

    companion object {
        const val DEFAULT_MANIFEST_URL = "https://example.com/glassweb/rootfs/manifest.json"
        private const val KEY_NGINX_PORT = "nginx_port"
        private const val KEY_APACHE_PORT = "apache_port"
        private const val KEY_FTP_PORT = "ftp_port"
        private const val KEY_FTP_USER = "ftp_user"
        private const val KEY_FTP_PASSWORD = "ftp_password"
        private const val KEY_PHP_PORT = "php_port"
        private const val KEY_MYSQL_PORT = "mysql_port"
        private const val KEY_LAN = "lan_enabled"
        private const val KEY_KEEP_AWAKE = "keep_awake"
        private const val KEY_REDUCED_MOTION = "reduced_motion"
        private const val KEY_THEME_MODE = "theme_mode"
        private const val KEY_MANIFEST_URL = "manifest_url"
        private const val KEY_MYSQL_PASSWORD = "mysql_root_password"
        private const val KEY_SITES = "sites_json"
        private const val KEY_PROXY_ROUTES = "proxy_routes_json"
        private const val KEY_NOIP_HOST = "noip_hostname"
        private const val KEY_NOIP_USER = "noip_user"
        private const val KEY_NOIP_PASSWORD = "noip_password"
        private val SITE_DIR_REGEX = Regex("[A-Za-z0-9][A-Za-z0-9._-]{0,40}")
        private val FTP_USER_REGEX = Regex("[A-Za-z0-9_.-]{1,32}")
        private val PROXY_TARGET_REGEX = Regex("^([A-Za-z0-9.\\-]+|\\[[0-9a-fA-F:]+]):(\\d{1,5})$")

        fun validatePorts(nginx: Int, apache: Int, php: Int, mysql: Int) {
            val entries = listOf(
                "Nginx" to nginx,
                "Apache" to apache,
                "PHP-FPM" to php,
                "MariaDB" to mysql,
            )
            for ((name, port) in entries) {
                require(port in 1024..65535) { "$name 端口必须在 1024–65535 之间" }
            }
            for (i in entries.indices) {
                for (j in i + 1 until entries.size) {
                    require(entries[i].second != entries[j].second) {
                        "${entries[i].first} 与 ${entries[j].first} 不能使用同一端口"
                    }
                }
            }
        }

        fun validateProxyTarget(target: String) {
            val match = PROXY_TARGET_REGEX.matchEntire(target)
            require(match != null) { "目标地址格式应为 host:port，例如 127.0.0.1:3000" }
            val port = match.groupValues[2].toIntOrNull()
            require(port != null && port in 1..65535) { "目标端口无效" }
        }

        fun generatePassword(length: Int = 20): String {
            val alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"
            val random = SecureRandom()
            return (1..length).map { alphabet[random.nextInt(alphabet.length)] }.joinToString("")
        }
    }
}
