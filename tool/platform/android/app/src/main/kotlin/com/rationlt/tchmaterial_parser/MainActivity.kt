package com.rationlt.tchmaterial_parser

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/**
 * 原生能力：
 *  1. 申请“所有文件访问”，用于直接写 /storage/emulated/0/Documents；
 *  2. SAF 目录选择与写入（用户想换目录时）；
 *  3. 没有权限时通过 MediaStore 写入 Download；
 *  4. 通过 FileProvider 把文件交给系统默认应用打开。
 */
class MainActivity : FlutterActivity() {

    private var pendingPick: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasAllFilesAccess" -> result.success(hasAllFilesAccess())
                    "requestAllFilesAccess" -> {
                        requestAllFilesAccess()
                        result.success(hasAllFilesAccess())
                    }
                    "pickDirectory" -> pickDirectory(result)
                    "persistDirectory" -> {
                        val uri = call.argument<String>("uri")
                        result.success(uri != null && persistTree(uri))
                    }
                    "publishFile" -> publishFile(call, result)
                    "openFile" -> {
                        val path = call.argument<String>("path")
                        result.success(path != null && openFile(path))
                    }
                    "openDirectory" -> {
                        val path = call.argument<String>("path")
                        result.success(path != null && openDirectory(path))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ------------------------------------------------------------------ 权限

    private fun hasAllFilesAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            true
        }
    }

    private fun requestAllFilesAccess() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:$packageName"),
                ),
            )
        } catch (error: Exception) {
            startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
        }
    }

    // ------------------------------------------------------------------ SAF

    private fun pickDirectory(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "上一次选择尚未结束", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, REQUEST_PICK_DIRECTORY)
        } catch (error: Exception) {
            pendingPick = null
            result.error("no_picker", "系统没有可用的目录选择器", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_PICK_DIRECTORY) return
        val pending = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
            return
        }
        pending.success(uri.toString())
    }

    private fun persistTree(uriString: String): Boolean {
        return try {
            val uri = Uri.parse(uriString)
            contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
            true
        } catch (error: Exception) {
            false
        }
    }

    // ------------------------------------------------------------------ 写出

    /**
     * 把临时文件发布到目标位置：
     *  mode = saf      → 写入用户选择的目录（可带子目录）
     *  mode = downloads → MediaStore 写入 Download（无需“所有文件访问”）
     *  documents 模式由 Dart 直接用文件 API 处理，这里不涉及。
     */
    private fun publishFile(call: MethodCall, result: MethodChannel.Result) {
        val sourcePath = call.argument<String>("sourcePath")
        val fileName = call.argument<String>("fileName")
        val subdirectory = call.argument<String>("subdirectory")
        val mode = call.argument<String>("mode")
        val treeUri = call.argument<String>("treeUri")
        if (sourcePath == null || fileName == null) {
            result.error("bad_args", "缺少源文件或文件名", null)
            return
        }
        val source = File(sourcePath)
        if (!source.exists()) {
            result.error("missing_source", "临时文件不存在", null)
            return
        }
        try {
            val display = when (mode) {
                "saf" -> {
                    if (treeUri == null) throw IllegalArgumentException("没有选择目录")
                    copyToTree(Uri.parse(treeUri), subdirectory, fileName, source)
                }
                else -> copyToDownloads(subdirectory, fileName, source)
            }
            result.success(display)
        } catch (error: Exception) {
            result.error("publish_failed", error.message ?: error.toString(), null)
        }
    }

    private fun copyToTree(treeUri: Uri, subdirectory: String?, fileName: String, source: File): String {
        var parent = DocumentsContract.buildDocumentUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri),
        )
        if (!subdirectory.isNullOrEmpty()) {
            for (segment in subdirectory.split('/')) {
                if (segment.isEmpty()) continue
                val child = DocumentsContract.createDocument(
                    contentResolver,
                    parent,
                    DocumentsContract.Document.MIME_TYPE_DIR,
                    segment,
                )
                if (child != null) parent = child
            }
        }
        val mime = mimeTypeOf(fileName)
        val document = DocumentsContract.createDocument(contentResolver, parent, mime, fileName)
            ?: throw IllegalStateException("无法在所选目录创建文件")
        contentResolver.openOutputStream(document, "w")?.use { output ->
            FileInputStream(source).use { input -> input.copyTo(output) }
        } ?: throw IllegalStateException("无法写入所选目录")
        return document.toString()
    }

    private fun copyToDownloads(subdirectory: String?, fileName: String, source: File): String {
        val relative = if (subdirectory.isNullOrEmpty()) {
            "${Environment.DIRECTORY_DOWNLOADS}/$DEFAULT_SUBDIRECTORY"
        } else {
            "${Environment.DIRECTORY_DOWNLOADS}/$subdirectory"
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = android.content.ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeTypeOf(fileName))
                put(MediaStore.Downloads.RELATIVE_PATH, relative)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val collection = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val uri = contentResolver.insert(collection, values)
                ?: throw IllegalStateException("无法在 Download 创建文件")
            contentResolver.openOutputStream(uri, "w")?.use { output ->
                FileInputStream(source).use { input -> input.copyTo(output) }
            }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            return "Download/$relative/$fileName"
        }
        // Android 9 及以下：直接写公共目录
        val directory = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), relative)
        directory.mkdirs()
        val target = File(directory, fileName)
        FileOutputStream(target).use { output ->
            FileInputStream(source).use { input -> input.copyTo(output) }
        }
        return target.absolutePath
    }

    // ------------------------------------------------------------------ 打开

    private fun openFile(path: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mimeTypeOf(path))
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "打开文件"))
            true
        } catch (error: Exception) {
            false
        }
    }

    private fun openDirectory(path: String): Boolean {
        val directory = File(path)
        val target = if (directory.isDirectory) directory else directory.parentFile ?: return false
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", target)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "resource/folder")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "打开文件夹"))
            true
        } catch (error: Exception) {
            false
        }
    }

    private fun mimeTypeOf(path: String): String {
        return when (path.substringAfterLast('.', "").lowercase()) {
            "pdf" -> "application/pdf"
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "wav" -> "audio/wav"
            "ogg" -> "audio/ogg"
            "flac" -> "audio/flac"
            "aac" -> "audio/aac"
            "wma" -> "audio/x-ms-wma"
            "ppt" -> "application/vnd.ms-powerpoint"
            "pptx" -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"
            "doc" -> "application/msword"
            "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            else -> "*/*"
        }
    }

    companion object {
        private const val CHANNEL = "tchmaterial/platform"
        private const val REQUEST_PICK_DIRECTORY = 4271
        private const val DEFAULT_SUBDIRECTORY = "Textbooks"
    }
}
