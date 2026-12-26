package com.glassweb.app.engine

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract

/**
 * Reads a user-picked directory (Storage Access Framework tree URI) without any
 * extra dependency: lists children, locates manifest.json and opens component files.
 */
object SafTree {
    data class Child(val name: String, val uri: Uri, val size: Long)

    fun children(context: Context, treeUri: Uri): List<Child> {
        val resolver = context.contentResolver
        val result = ArrayList<Child>()
        try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
            resolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_SIZE,
                ),
                null,
                null,
                null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.getString(0) ?: continue
                    val name = cursor.getString(1) ?: continue
                    val size = if (cursor.isNull(2)) -1L else cursor.getLong(2)
                    result.add(Child(name, DocumentsContract.buildDocumentUriUsingTree(treeUri, id), size))
                }
            }
        } catch (_: Exception) {
            // Unreadable/revoked tree: behave like an empty directory.
        }
        return result
    }

    fun findChild(context: Context, treeUri: Uri, name: String): Uri? =
        children(context, treeUri).firstOrNull { it.name == name }?.uri

    /** Returns (file name, content) of the first JSON file that looks like a manifest. */
    fun findManifest(context: Context, treeUri: Uri): Pair<String, String>? {
        val kids = children(context, treeUri)
        val preferred = listOf("manifest.local.json", "manifest.json") +
            kids.filter { it.name.lowercase().endsWith(".json") }.map { it.name }
        for (name in preferred.distinct()) {
            val child = kids.firstOrNull { it.name == name } ?: continue
            val text = try {
                context.contentResolver.openInputStream(child.uri)?.bufferedReader()?.use { it.readText() }
            } catch (_: Exception) {
                null
            } ?: continue
            if (text.contains("\"components\"")) return name to text
        }
        return null
    }
}
