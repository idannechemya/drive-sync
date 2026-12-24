package com.drivesync.drive_sync

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.drivesync.drive_sync/saf"
        private const val REQUEST_PICK_TREE = 41029
        private const val TEMP_PREFIX = ".drivesync_tmp_"
    }

    private val executor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val docIdCache = ConcurrentHashMap<String, String>()
    private var pendingPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickTree" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "Folder picker is already open", null)
                            return@setMethodCallHandler
                        }
                        pendingPickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQUEST_PICK_TREE)
                    }

                    "hasTreePermission" -> {
                        val uriStr = call.argument<String>("treeUri")
                        if (uriStr.isNullOrEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val hasPerm = contentResolver.persistedUriPermissions.any { perm ->
                            perm.uri.toString() == uriStr &&
                                perm.isReadPermission &&
                                perm.isWritePermission
                        }
                        result.success(hasPerm)
                    }

                    "scanTree" -> {
                        val uriStr = call.argument<String>("treeUri") ?: ""
                        val ignorePatterns =
                            call.argument<List<String>>("ignorePatterns") ?: emptyList()
                        runBackground(result) {
                            scanTree(Uri.parse(uriStr), ignorePatterns)
                        }
                    }

                    "createDir" -> {
                        val uriStr = call.argument<String>("treeUri") ?: ""
                        val relPath = call.argument<String>("relativePath") ?: ""
                        runBackground(result) {
                            ensureFolderChain(Uri.parse(uriStr), relPath)
                            true
                        }
                    }

                    "copyFromTreeToTemp" -> {
                        val uriStr = call.argument<String>("treeUri") ?: ""
                        val relPath = call.argument<String>("relativePath") ?: ""
                        val destPath = call.argument<String>("destPath") ?: ""
                        runBackground(result) {
                            copyFromTreeToTemp(Uri.parse(uriStr), relPath, destPath)
                            destPath
                        }
                    }

                    "writeFileToTree" -> {
                        val uriStr = call.argument<String>("treeUri") ?: ""
                        val relPath = call.argument<String>("relativePath") ?: ""
                        val srcPath = call.argument<String>("srcPath") ?: ""
                        runBackground(result) {
                            writeFileToTree(Uri.parse(uriStr), relPath, srcPath)
                            true
                        }
                    }

                    "deletePath" -> {
                        val uriStr = call.argument<String>("treeUri") ?: ""
                        val relPath = call.argument<String>("relativePath") ?: ""
                        runBackground(result) {
                            deletePath(Uri.parse(uriStr), relPath)
                            true
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_PICK_TREE) {
            val pending = pendingPickResult
            pendingPickResult = null
            if (pending == null) return

            val treeUri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (treeUri == null) {
                pending.success(null)
                return
            }

            try {
                contentResolver.takePersistableUriPermission(
                    treeUri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            } catch (_: SecurityException) {
                // Some providers grant non-persistable permissions; proceed anyway.
            }

            val label = formatTreeLabel(treeUri)
            pending.success(
                mapOf(
                    "uri" to treeUri.toString(),
                    "label" to label
                )
            )
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun runBackground(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(
                        "SAF_ERROR",
                        e.message ?: e.toString(),
                        null
                    )
                }
            }
        }
    }

    private fun formatTreeLabel(treeUri: Uri): String {
        return try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val colonIdx = docId.indexOf(':')
            if (colonIdx != -1) {
                val volume = docId.substring(0, colonIdx)
                val rel = docId.substring(colonIdx + 1)
                when {
                    volume == "primary" && rel.isNotEmpty() -> rel
                    volume == "primary" -> "Internal Storage"
                    rel.isNotEmpty() -> "$volume/$rel"
                    else -> volume
                }
            } else {
                docId
            }
        } catch (_: Exception) {
            treeUri.lastPathSegment ?: treeUri.toString()
        }
    }

    private fun cacheKey(treeUri: Uri, relPath: String): String =
        "${treeUri}|$relPath"

    private fun scanTree(
        treeUri: Uri,
        ignorePatterns: List<String>
    ): List<Map<String, Any?>> {
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val compiledMatchers = ignorePatterns
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .map { compileGlob(it) }

        val prefixToClear = "${treeUri}|"
        docIdCache.keys.removeIf { it.startsWith(prefixToClear) }
        docIdCache[cacheKey(treeUri, "")] = rootDocId

        val entries = ArrayList<Map<String, Any?>>()
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )

        fun walk(parentDocId: String, prefix: String) {
            val childrenUri =
                DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
            val subDirs = ArrayList<Pair<String, String>>()

            contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                val idCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                val modCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

                while (cursor.moveToNext()) {
                    val docId = if (idCol >= 0) cursor.getString(idCol) else null
                    val name = if (nameCol >= 0) cursor.getString(nameCol) else null
                    if (docId.isNullOrEmpty() || name.isNullOrEmpty()) continue

                    val relPath = if (prefix.isEmpty()) name else "$prefix/$name"
                    if (shouldIgnore(relPath, compiledMatchers)) continue

                    val mime = if (mimeCol >= 0) cursor.getString(mimeCol) ?: "" else ""
                    val isDir = mime == DocumentsContract.Document.MIME_TYPE_DIR
                    val lastMod =
                        if (modCol >= 0 && !cursor.isNull(modCol)) cursor.getLong(modCol) else null

                    docIdCache[cacheKey(treeUri, relPath)] = docId

                    if (isDir) {
                        entries.add(
                            mapOf(
                                "relativePath" to relPath,
                                "isDirectory" to true,
                                "size" to 0L,
                                "md5" to null,
                                "modifiedMs" to lastMod
                            )
                        )
                        subDirs.add(docId to relPath)
                    } else {
                        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                        val (computedSize, md5Hex) = computeMd5AndSize(docUri)
                        val reportedSize =
                            if (sizeCol >= 0 && !cursor.isNull(sizeCol)) cursor.getLong(sizeCol)
                            else computedSize
                        entries.add(
                            mapOf(
                                "relativePath" to relPath,
                                "isDirectory" to false,
                                "size" to if (computedSize >= 0L) computedSize else reportedSize,
                                "md5" to md5Hex,
                                "modifiedMs" to lastMod
                            )
                        )
                    }
                }
            }

            for ((subId, subRel) in subDirs) {
                walk(subId, subRel)
            }
        }

        walk(rootDocId, "")
        return entries
    }

    private fun computeMd5AndSize(docUri: Uri): Pair<Long, String> {
        val digest = MessageDigest.getInstance("MD5")
        var total = 0L
        val buffer = ByteArray(64 * 1024)
        contentResolver.openInputStream(docUri)?.use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
                total += read
            }
        } ?: throw IllegalStateException("Cannot open input stream for $docUri")

        val hex = digest.digest().joinToString("") { "%02x".format(it) }
        return total to hex
    }

    private fun findChildDocId(treeUri: Uri, parentDocId: String, targetName: String): String? {
        val childrenUri =
            DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME
        )
        contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext()) {
                val name = if (nameCol >= 0) cursor.getString(nameCol) else null
                if (name == targetName && idCol >= 0) {
                    return cursor.getString(idCol)
                }
            }
        }
        return null
    }

    private fun resolveDocumentId(treeUri: Uri, relPath: String): String? {
        if (relPath.isEmpty()) return DocumentsContract.getTreeDocumentId(treeUri)
        docIdCache[cacheKey(treeUri, relPath)]?.let { return it }

        var currentId = DocumentsContract.getTreeDocumentId(treeUri)
        val segments = relPath.split('/').filter { it.isNotEmpty() }
        val built = StringBuilder()
        for (segment in segments) {
            if (built.isNotEmpty()) built.append('/')
            built.append(segment)
            val key = cacheKey(treeUri, built.toString())
            val cached = docIdCache[key]
            if (cached != null) {
                currentId = cached
            } else {
                val found = findChildDocId(treeUri, currentId, segment) ?: return null
                docIdCache[key] = found
                currentId = found
            }
        }
        return currentId
    }

    private fun ensureFolderChain(treeUri: Uri, relFolderPath: String): String {
        var currentId = DocumentsContract.getTreeDocumentId(treeUri)
        if (relFolderPath.isEmpty()) return currentId

        val segments = relFolderPath.split('/').filter { it.isNotEmpty() }
        val built = StringBuilder()
        for (segment in segments) {
            if (built.isNotEmpty()) built.append('/')
            built.append(segment)
            val pathSoFar = built.toString()
            val key = cacheKey(treeUri, pathSoFar)

            val existing = docIdCache[key] ?: findChildDocId(treeUri, currentId, segment)
            if (existing != null) {
                docIdCache[key] = existing
                currentId = existing
            } else {
                val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, currentId)
                val createdUri = DocumentsContract.createDocument(
                    contentResolver,
                    parentUri,
                    DocumentsContract.Document.MIME_TYPE_DIR,
                    segment
                ) ?: throw IllegalStateException("Failed to create folder '$pathSoFar'")
                val createdId = DocumentsContract.getDocumentId(createdUri)
                docIdCache[key] = createdId
                currentId = createdId
            }
        }
        return currentId
    }

    private fun copyFromTreeToTemp(treeUri: Uri, relPath: String, destPath: String) {
        val docId = resolveDocumentId(treeUri, relPath)
            ?: throw IllegalStateException("File not found in selected folder: $relPath")
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        val outFile = File(destPath)
        outFile.parentFile?.mkdirs()

        contentResolver.openInputStream(docUri)?.use { input ->
            FileOutputStream(outFile).use { output ->
                input.copyTo(output, bufferSize = 64 * 1024)
            }
        } ?: throw IllegalStateException("Cannot read file: $relPath")
    }

    private fun writeFileToTree(treeUri: Uri, relPath: String, srcPath: String) {
        val slashIdx = relPath.lastIndexOf('/')
        val parentRel = if (slashIdx == -1) "" else relPath.substring(0, slashIdx)
        val fileName = if (slashIdx == -1) relPath else relPath.substring(slashIdx + 1)

        val parentDocId = ensureFolderChain(treeUri, parentRel)
        val existingDocId =
            docIdCache[cacheKey(treeUri, relPath)] ?: findChildDocId(treeUri, parentDocId, fileName)

        val targetUri = if (existingDocId != null) {
            DocumentsContract.buildDocumentUriUsingTree(treeUri, existingDocId)
        } else {
            val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
            val created = DocumentsContract.createDocument(
                contentResolver,
                parentUri,
                "application/octet-stream",
                fileName
            ) ?: throw IllegalStateException("Failed to create file '$relPath'")
            docIdCache[cacheKey(treeUri, relPath)] = DocumentsContract.getDocumentId(created)
            created
        }

        val srcFile = File(srcPath)
        val stream = try {
            contentResolver.openOutputStream(targetUri, "wt")
        } catch (_: Exception) {
            contentResolver.openOutputStream(targetUri, "w")
        } ?: throw IllegalStateException("Cannot open output stream for '$relPath'")

        stream.use { output ->
            FileInputStream(srcFile).use { input ->
                input.copyTo(output, bufferSize = 64 * 1024)
            }
            output.flush()
        }
    }

    private fun deletePath(treeUri: Uri, relPath: String) {
        val docId = resolveDocumentId(treeUri, relPath) ?: return
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        try {
            DocumentsContract.deleteDocument(contentResolver, docUri)
        } finally {
            docIdCache.remove(cacheKey(treeUri, relPath))
        }
    }

    private data class CompiledGlob(val regex: Regex, val isPathPattern: Boolean)

    private fun compileGlob(pattern: String): CompiledGlob {
        val normalized = pattern.replace('\\', '/')
        val sb = StringBuilder("^")
        var i = 0
        while (i < normalized.length) {
            when (val ch = normalized[i]) {
                '*' -> {
                    if (i + 1 < normalized.length && normalized[i + 1] == '*') {
                        sb.append(".*")
                        i++
                    } else {
                        sb.append("[^/]*")
                    }
                }
                '?' -> sb.append("[^/]")
                '.', '+', '^', '$', '(', ')', '[', ']', '{', '}', '|', '\\' -> {
                    sb.append('\\').append(ch)
                }
                else -> sb.append(ch)
            }
            i++
        }
        sb.append('$')
        return CompiledGlob(
            regex = Regex(sb.toString(), RegexOption.IGNORE_CASE),
            isPathPattern = normalized.contains('/')
        )
    }

    private fun shouldIgnore(relPath: String, matchers: List<CompiledGlob>): Boolean {
        val segments = relPath.split('/')
        if (segments.any { it.startsWith(TEMP_PREFIX) }) return true
        for (matcher in matchers) {
            if (matcher.isPathPattern) {
                if (matcher.regex.matches(relPath)) return true
            } else {
                if (segments.any { matcher.regex.matches(it) }) return true
            }
        }
        return false
    }
}
