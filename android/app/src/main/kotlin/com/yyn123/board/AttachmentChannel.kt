package com.yyn123.board

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

internal class AttachmentChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val pickRequest = 4106
    private val saveRequest = 4107
    private val limit = 25 * 1024 * 1024
    private val directory = File(activity.filesDir, "attachments").canonicalFile
    private var pending: MethodChannel.Result? = null
    private var source: File? = null
    private var remaining = 0

    init {
        MethodChannel(messenger, "board/files").setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "正在处理附件", null)
            return
        }
        try {
            when (call.method) {
                "pickFiles" -> {
                    require(File(call.argument<String>("dir")!!).canonicalFile == directory)
                    remaining = call.argument<Int>("max") ?: 0
                    require(remaining in 1..5)
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, remaining > 1)
                    }
                    pending = result
                    activity.startActivityForResult(intent, pickRequest)
                }
                "openFile", "saveFile" -> {
                    val file = File(call.argument<String>("path")!!).canonicalFile
                    require(file.parentFile == directory && file.name.matches(Regex("[a-f0-9]{64}")))
                    if (!file.isFile) throw FileError("附件不存在")
                    val name = checkedName(call.argument<String>("name"))
                    val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(
                        name.substringAfterLast('.', "").lowercase()
                    ) ?: "application/octet-stream"
                    if (call.method == "openFile") {
                        val uri = FileProvider.getUriForFile(
                            activity, "${activity.packageName}.fileprovider", file, name
                        )
                        activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, mime)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        })
                        result.success(true)
                    } else {
                        source = file
                        pending = result
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(Intent.EXTRA_TITLE, name)
                        }
                        activity.startActivityForResult(intent, saveRequest)
                    }
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            pending = null
            source = null
            val message = when (e) {
                is ActivityNotFoundException -> if (call.method == "openFile") "没有可打开此附件的应用" else "无法打开文件选择器"
                is FileError -> e.message
                else -> "附件操作失败"
            }
            result.error("file", message, null)
        }
    }

    fun handleResult(request: Int, code: Int, data: Intent?) {
        if (request != pickRequest && request != saveRequest) return
        val result = pending ?: return
        val file = source
        source = null
        if (code != Activity.RESULT_OK || data == null) {
            pending = null
            if (request == pickRequest) result.success(emptyList<Any>()) else result.success(false)
            return
        }
        Thread {
            try {
                val response: Any = if (request == pickRequest) {
                    importFiles(data)
                } else {
                    val target = data.data ?: throw FileError("保存失败")
                    require(target.scheme == "content")
                    file!!.inputStream().use { input ->
                        activity.contentResolver.openOutputStream(target, "wt")?.use { output ->
                            input.copyTo(output, 65536)
                        } ?: throw FileError("保存失败")
                    }
                    true
                }
                activity.runOnUiThread {
                    pending = null
                    result.success(response)
                }
            } catch (e: Exception) {
                activity.runOnUiThread {
                    pending = null
                    val fallback = if (request == pickRequest) "附件读取失败" else "保存失败"
                    result.error("file", (e as? FileError)?.message ?: fallback, null)
                }
            }
        }.start()
    }

    private class FileError(message: String) : Exception(message)

    private fun checkedName(value: String?): String {
        val name = value?.trim().orEmpty()
        if (name.isBlank() || name == "." || name == ".." || name.codePointCount(0, name.length) > 255 ||
            name.any { it == '/' || it == '\\' || it.isISOControl() }
        ) throw FileError("文件名无效")
        return name
    }

    private fun importFiles(data: Intent): List<Map<String, Any>> {
        val uris = linkedSetOf<Uri>()
        data.data?.let(uris::add)
        data.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).uri?.let(uris::add)
                if (uris.size > remaining) throw FileError("最多可再选择 ${remaining} 个附件")
            }
        }
        directory.mkdirs()
        val created = mutableListOf<File>()
        try {
            return uris.map { uri ->
                require(uri.scheme == "content")
                val name = activity.contentResolver.query(
                    uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
                )?.use { if (it.moveToFirst()) it.getString(0) else null }
                copyFile(uri, checkedName(name), created)
            }.distinctBy { it["id"] }
        } catch (e: Exception) {
            created.forEach { it.delete() }
            throw e
        }
    }

    private fun copyFile(uri: Uri, name: String, created: MutableList<File>): Map<String, Any> {
        val temp = File.createTempFile("pick-", ".tmp", directory)
        try {
            val digest = MessageDigest.getInstance("SHA-256")
            var size = 0
            activity.contentResolver.openInputStream(uri)?.use { input ->
                temp.outputStream().use { output ->
                    val buffer = ByteArray(65536)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        size += n
                        if (size > limit) throw FileError("单个附件不能超过 25 MB")
                        digest.update(buffer, 0, n)
                        output.write(buffer, 0, n)
                    }
                }
            } ?: throw FileError("附件读取失败")
            if (size == 0) throw FileError("附件不能为空")
            val id = digest.digest().joinToString("") { "%02x".format(it) }
            val destination = File(directory, id)
            if (!destination.exists() || destination.length() != size.toLong()) {
                if (!temp.renameTo(destination)) throw FileError("附件保存失败")
                created.add(destination)
            }
            return mapOf("id" to id, "name" to name, "size" to size)
        } finally {
            temp.delete()
        }
    }
}
