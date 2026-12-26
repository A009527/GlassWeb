package com.glassweb.app.engine

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** File operations scoped to the site document root (data/sites). */
class FileManager(
    private val context: Context,
    private val paths: EnginePaths,
) {
    private val root: File
        get() = paths.sitesDir.canonicalFile

    private fun resolve(relPath: String): File {
        val file = if (relPath.isBlank()) root else PathGuard.resolve(root, relPath)
        return file
    }

    private fun relOf(file: File): String =
        file.canonicalPath.removePrefix(root.path).trimStart(File.separatorChar)

    fun listDir(relPath: String): List<Map<String, Any?>> {
        val dir = resolve(relPath)
        if (!dir.isDirectory) throw IOException("不是目录: $relPath")
        return (dir.listFiles() ?: emptyArray())
            .sortedWith(compareBy({ !it.isDirectory }, { it.name.lowercase() }))
            .map {
                mapOf(
                    "name" to it.name,
                    "path" to relOf(it),
                    "isDir" to it.isDirectory,
                    "size" to if (it.isFile) it.length() else 0L,
                    "modified" to it.lastModified(),
                )
            }
    }

    fun readText(relPath: String, maxBytes: Int = 512 * 1024): Map<String, Any?> {
        val file = resolve(relPath)
        if (!file.isFile) throw IOException("文件不存在: $relPath")
        val size = file.length()
        val truncated = size > maxBytes
        val bytes = file.inputStream().use { input ->
            val buffer = ByteArray(minOf(size, maxBytes.toLong()).toInt())
            var offset = 0
            while (offset < buffer.size) {
                val n = input.read(buffer, offset, buffer.size - offset)
                if (n < 0) break
                offset += n
            }
            buffer.copyOf(offset)
        }
        return mapOf(
            "content" to String(bytes, Charsets.UTF_8),
            "truncated" to truncated,
            "size" to size,
        )
    }

    fun writeText(relPath: String, content: String) {
        if (relPath.isBlank()) throw IOException("非法文件路径")
        val file = resolve(relPath)
        if (file.isDirectory) throw IOException("目标是目录: $relPath")
        file.parentFile?.mkdirs()
        file.writeText(content)
    }

    fun createDir(relPath: String) {
        if (relPath.isBlank()) throw IOException("非法目录路径")
        val dir = resolve(relPath)
        if (!dir.mkdirs() && !dir.isDirectory) throw IOException("无法创建目录: $relPath")
    }

    fun delete(relPath: String) {
        if (relPath.isBlank()) throw IOException("不能删除站点根目录")
        val file = resolve(relPath)
        if (!file.exists()) throw IOException("路径不存在: $relPath")
        if (!file.deleteRecursively()) throw IOException("删除失败: $relPath")
    }

    fun rename(relPath: String, newName: String) {
        if (relPath.isBlank()) throw IOException("不能重命名站点根目录")
        val cleaned = newName.trim()
        if (cleaned.isEmpty() || cleaned == "." || cleaned == ".." ||
            cleaned.contains('/') || cleaned.contains('\\')
        ) {
            throw IOException("名称非法: $newName")
        }
        val source = resolve(relPath)
        if (!source.exists()) throw IOException("路径不存在: $relPath")
        val target = resolve(
            (relOf(source).substringBeforeLast('/', "") + "/" + cleaned).trimStart('/'),
        )
        if (target.exists()) throw IOException("目标已存在: $cleaned")
        if (!source.renameTo(target)) throw IOException("重命名失败")
    }

    /** Zips [relPath] and stores it in Downloads/GlassWeb (API 29+) or app external files. */
    fun exportZip(relPath: String, fileName: String? = null): Map<String, Any?> {
        val source = resolve(relPath)
        if (!source.exists()) throw IOException("路径不存在: $relPath")
        val baseName = source.name.ifBlank { "site" }
        val zipName = fileName?.takeIf { it.isNotBlank() } ?: "$baseName.zip"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, zipName)
                put(MediaStore.Downloads.MIME_TYPE, "application/zip")
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/GlassWeb")
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IOException("无法在下载目录创建文件")
            try {
                resolver.openOutputStream(uri)?.use { writeZip(source, it) }
                    ?: throw IOException("无法写入下载目录")
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
            return mapOf("savedTo" to "Downloads/GlassWeb/$zipName", "uri" to uri.toString())
        }

        val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "GlassWeb")
        dir.mkdirs()
        val target = File(dir, zipName)
        FileOutputStream(target).use { writeZip(source, it) }
        return mapOf("savedTo" to target.absolutePath, "uri" to null)
    }

    private fun writeZip(source: File, output: java.io.OutputStream) {
        ZipOutputStream(output.buffered()).use { zip ->
            val baseParent = source.parentFile?.canonicalPath ?: ""
            if (source.isDirectory) {
                source.walkTopDown().filter { it != source }.forEach { file ->
                    val entryName = file.canonicalPath.removePrefix(baseParent).trimStart(File.separatorChar)
                    if (file.isDirectory) {
                        zip.putNextEntry(ZipEntry(entryName + "/"))
                        zip.closeEntry()
                    } else {
                        zip.putNextEntry(ZipEntry(entryName))
                        file.inputStream().use { it.copyTo(zip, 64 * 1024) }
                        zip.closeEntry()
                    }
                }
            } else {
                zip.putNextEntry(ZipEntry(source.name))
                source.inputStream().use { it.copyTo(zip, 64 * 1024) }
                zip.closeEntry()
            }
        }
    }

    /** Extracts an archive chosen through the system document picker into the site root. */
    fun importArchive(uri: Uri): Map<String, Any?> {
        val displayName = queryDisplayName(uri) ?: "import.zip"
        val safeName = displayName.replace(Regex("[^A-Za-z0-9._-]"), "_").ifEmpty { "import.zip" }
        val temp = File(context.cacheDir, "import-${System.currentTimeMillis()}-$safeName")
        try {
            context.contentResolver.openInputStream(uri)?.use { input ->
                temp.outputStream().use { input.copyTo(it, 64 * 1024) }
            } ?: throw IOException("无法读取所选文件")
            paths.sitesDir.mkdirs()
            ArchiveExtractor.extract(temp, paths.sitesDir)
            return mapOf("name" to displayName, "extractedTo" to "sites")
        } finally {
            temp.delete()
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else null
                }
        } catch (_: Exception) {
            null
        }
    }
}
