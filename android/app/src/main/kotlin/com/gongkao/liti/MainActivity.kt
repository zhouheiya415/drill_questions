package com.gongkao.liti

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Minimal Storage Access Framework bridge.
 *
 * Syncthing shares a normal folder on the device. Android restricts direct
 * filesystem access, so the user grants a folder once and the app reads/writes
 * the single sync file through the returned tree/document URIs.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "liti/storage"
    private val requestFolder = 4101
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> pickFolder(result)
                    "readFile" -> {
                        val uri = call.argument<String>("uri")?.let(Uri::parse)
                        if (uri == null) {
                            result.error("bad_args", "缺少文件地址", null)
                        } else {
                            readFile(uri, result)
                        }
                    }
                    "writeFile" -> {
                        val uri = call.argument<String>("uri")?.let(Uri::parse)
                        val name = call.argument<String>("name")
                        val content = call.argument<String>("content")
                        if (uri == null || name.isNullOrBlank() || content == null) {
                            result.error("bad_args", "缺少文件参数", null)
                        } else {
                            writeFile(uri, name, content, result)
                        }
                    }
                    "exists" -> {
                        val uri = call.argument<String>("uri")?.let(Uri::parse)
                        val name = call.argument<String>("name")
                        if (uri == null || name.isNullOrBlank()) {
                            result.error("bad_args", "缺少文件参数", null)
                        } else {
                            result.success(findFile(uri, name) != null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingResult != null) {
            result.error("busy", "正在等待文件夹选择", null)
            return
        }
        pendingResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        }
        startActivityForResult(intent, requestFolder)
    }

    @Deprecated("Uses the activity result callback required by the SAF picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != requestFolder) return
        val result = pendingResult
        pendingResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result?.success(null)
            return
        }
        val uri = data.data!!
        val flags = data.flags and
            (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        try {
            contentResolver.takePersistableUriPermission(uri, flags)
        } catch (_: SecurityException) {
            // Some providers do not support persistable permissions.
        }
        result?.success(uri.toString())
    }

    private fun findFile(treeUri: Uri, name: String): Uri? {
        val treeDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            treeDocumentId,
        )
        contentResolver.query(
            childrenUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            ),
            null,
            null,
            null,
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                if (cursor.getString(1) == name) {
                    return DocumentsContract.buildDocumentUriUsingTree(
                        treeUri,
                        cursor.getString(0),
                    )
                }
            }
        }
        return null
    }

    private fun readFile(uri: Uri, result: MethodChannel.Result) {
        try {
            val text = contentResolver.openInputStream(uri)?.bufferedReader()?.use {
                it.readText()
            }
            result.success(text ?: "")
        } catch (error: Exception) {
            result.error("read_failed", error.message ?: "读取同步文件失败", null)
        }
    }

    private fun writeFile(
        uri: Uri,
        name: String,
        content: String,
        result: MethodChannel.Result,
    ) {
        try {
            val target = findFile(uri, name)
                ?: DocumentsContract.createDocument(
                    contentResolver,
                    DocumentsContract.buildDocumentUriUsingTree(
                        uri,
                        DocumentsContract.getTreeDocumentId(uri),
                    ),
                    "application/json",
                    name,
                )
                ?: throw IllegalStateException("无法创建同步文件")
            contentResolver.openOutputStream(target, "wt")?.bufferedWriter()?.use {
                it.write(content)
            } ?: throw IllegalStateException("无法打开同步文件")
            result.success(null)
        } catch (error: Exception) {
            result.error("write_failed", error.message ?: "写入同步文件失败", null)
        }
    }
}
