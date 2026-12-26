package com.glassweb.app.engine

import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** The three bundled services, in start order. */
enum class ServiceId(val id: String, val displayName: String) {
    MYSQL("mysql", "MariaDB"),
    PHP("php", "PHP-FPM"),
    FTP("ftp", "FTP"),
    APACHE("apache", "Apache"),
    NGINX("nginx", "Nginx");

    companion object {
        fun fromId(id: String): ServiceId? = entries.firstOrNull { it.id == id }
    }
}

/** A user-defined website served by Nginx or Apache on its own port. */
data class Site(
    val id: String,
    val name: String,
    val dir: String,
    val port: Int,
    val engine: String,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "id" to id,
        "name" to name,
        "dir" to dir,
        "port" to port,
        "engine" to engine,
    )

    companion object {
        fun fromJson(obj: JSONObject) = Site(
            id = obj.optString("id"),
            name = obj.optString("name"),
            dir = obj.optString("dir"),
            port = obj.optInt("port"),
            engine = obj.optString("engine", "nginx"),
        )
    }
}

/** A local port forwarded to another host:port through Nginx (proxy_pass). */
data class ProxyRoute(
    val id: String,
    val port: Int,
    val target: String,
) {
    fun toMap(): Map<String, Any?> = mapOf("id" to id, "port" to port, "target" to target)

    companion object {
        fun fromJson(obj: JSONObject) = ProxyRoute(
            id = obj.optString("id"),
            port = obj.optInt("port"),
            target = obj.optString("target"),
        )
    }
}

enum class ServiceState(val wire: String) {
    STOPPED("stopped"),
    STARTING("starting"),
    RUNNING("running"),
    STOPPING("stopping"),
    ERROR("error");

    companion object {
        fun fromWire(wire: String): ServiceState = entries.firstOrNull { it.wire == wire } ?: STOPPED
    }
}

data class ServiceSnapshot(
    val id: ServiceId,
    val state: ServiceState,
    val pid: Int?,
    val port: Int,
    val lastError: String? = null,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "id" to id.id,
        "name" to id.displayName,
        "state" to state.wire,
        "pid" to pid,
        "port" to port,
        "lastError" to lastError,
    )
}

data class RootfsComponent(
    val id: String,
    val name: String,
    val version: String,
    val url: String,
    val sha256: String,
    val size: Long,
    val filename: String,
)

data class RootfsManifest(
    val version: String,
    val arch: String,
    val components: List<RootfsComponent>,
    val criticalFiles: List<String>,
    val notes: String? = null,
    val minAppVersion: String? = null,
    val mysqlRootBinaries: List<String> = emptyList(),
) {
    val totalSize: Long get() = components.sumOf { it.size }

    fun toMap(): Map<String, Any?> = mapOf(
        "version" to version,
        "arch" to arch,
        "notes" to notes,
        "minAppVersion" to minAppVersion,
        "totalSize" to totalSize,
        "criticalFiles" to criticalFiles,
        "components" to components.map {
            mapOf(
                "id" to it.id,
                "name" to it.name,
                "version" to it.version,
                "url" to it.url,
                "sha256" to it.sha256,
                "size" to it.size,
                "filename" to it.filename,
            )
        },
    )
}

class ManifestException(message: String) : Exception(message)

/**
 * Parses and validates the rootfs manifest.json.
 *
 * Expected shape:
 * ```json
 * {
 *   "version": "1.0.0",
 *   "arch": "arm64-v8a",
 *   "criticalFiles": ["bin/nginx", "bin/php-fpm", "bin/mariadbd"],
 *   "components": [
 *     {"id": "nginx", "name": "Nginx", "version": "1.27.0",
 *      "url": "https://.../nginx.tar.gz", "sha256": "<64 hex>", "size": 123456, "filename": "nginx.tar.gz"}
 *   ]
 * }
 * ```
 */
object ManifestCodec {
    private val SHA256 = Regex("^[0-9a-fA-F]{64}$")

    fun parse(json: String): RootfsManifest {
        val root = try {
            JSONObject(json)
        } catch (e: Exception) {
            throw ManifestException("manifest.json 不是合法的 JSON: ${e.message}")
        }
        val version = root.optString("version").trim()
        if (version.isEmpty()) throw ManifestException("manifest 缺少 version 字段")
        val arch = root.optString("arch").trim()
        if (arch.isEmpty()) throw ManifestException("manifest 缺少 arch 字段")

        val array: JSONArray = root.optJSONArray("components")
            ?: throw ManifestException("manifest 缺少 components 数组")
        if (array.length() == 0) throw ManifestException("manifest 中没有任何组件")

        val components = ArrayList<RootfsComponent>(array.length())
        val seenIds = HashSet<String>()
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: throw ManifestException("components[$i] 不是对象")
            val id = obj.optString("id").trim()
            if (id.isEmpty()) throw ManifestException("components[$i] 缺少 id")
            if (!seenIds.add(id)) throw ManifestException("组件 id 重复: $id")
            val url = obj.optString("url").trim()
            if (!url.startsWith("http://") && !url.startsWith("https://")) {
                throw ManifestException("组件 $id 的 url 必须是 http/https 地址")
            }
            val sha = obj.optString("sha256").trim()
            if (!SHA256.matches(sha)) throw ManifestException("组件 $id 的 sha256 必须是 64 位十六进制")
            val size = obj.optLong("size", -1L)
            if (size < 0) throw ManifestException("组件 $id 的 size 无效")
            val filename = obj.optString("filename").trim().ifEmpty {
                url.substringBefore('?').substringAfterLast('/')
            }
            if (filename.isEmpty() || filename.contains('/') || filename.contains('\\') || filename == "..") {
                throw ManifestException("组件 $id 的 filename 非法")
            }
            components.add(
                RootfsComponent(
                    id = id,
                    name = obj.optString("name").trim().ifEmpty { id },
                    version = obj.optString("version").trim().ifEmpty { "-" },
                    url = url,
                    sha256 = sha.lowercase(),
                    size = size,
                    filename = filename,
                ),
            )
        }

        val critical = root.optJSONArray("criticalFiles")
        val criticalFiles = ArrayList<String>()
        if (critical != null) {
            for (i in 0 until critical.length()) {
                val path = critical.optString(i).trim()
                if (path.isNotEmpty()) criticalFiles.add(path)
            }
        }

        val minApp = root.optString("minAppVersion").trim().ifEmpty { null }
        return RootfsManifest(
            version = version,
            arch = arch,
            components = components,
            criticalFiles = criticalFiles,
            notes = root.optString("notes").trim().ifEmpty { null },
            minAppVersion = minApp,
        )
    }
}

/** Matches the manifest architecture against the device's supported ABIs. */
object ArchMatcher {
    fun matches(manifestArch: String, deviceAbis: List<String>): Boolean {
        val arch = manifestArch.lowercase().trim()
        return deviceAbis.any { abi ->
            val a = abi.lowercase()
            when (arch) {
                "arm64-v8a", "arm64", "aarch64" -> a == "arm64-v8a" || a == "arm64" || a == "aarch64"
                "armeabi-v7a", "arm", "armv7", "armv7l" -> a == "armeabi-v7a" || a == "armeabi"
                "x86_64", "x64" -> a == "x86_64"
                "x86", "i686" -> a == "x86"
                else -> arch == a
            }
        }
    }

    /** True when a device with [deviceAbis] (ordered best-first) prefers 64-bit. */
    fun prefers64Bit(deviceAbis: List<String>): Boolean =
        deviceAbis.firstOrNull()?.contains("64") == true
}

/** Maps a rootfs-relative path safely inside [root], rejecting path traversal. */
object PathGuard {
    fun resolve(root: File, relative: String): File {
        val cleaned = relative.replace('\\', '/').trim().trimStart('/')
        val canonicalRoot = root.canonicalFile
        val candidate = File(canonicalRoot, cleaned).canonicalFile
        if (candidate != canonicalRoot &&
            !candidate.path.startsWith(canonicalRoot.path + File.separator)
        ) {
            throw SecurityException("路径越界: $relative")
        }
        return candidate
    }
}
