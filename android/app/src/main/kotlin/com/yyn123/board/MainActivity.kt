package com.yyn123.board

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.charset.Charset

class MainActivity : FlutterActivity() {
    private lateinit var attachments: AttachmentChannel
    private val channelName = "haowai/native"

    private val pickImageRequest = 4101
    private val exportTextRequest = 4102
    private val importTextRequest = 4103
    private val saveImageRequest = 4104
    private val calendarPermissionRequest = 4105

    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportContent: String? = null
    private var pendingImportResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveBytes: ByteArray? = null
    private var pendingSavePath: String? = null
    private var pendingCalendarResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        attachments = AttachmentChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.success("missing")
                        } else {
                            result.success(installApk(path))
                        }
                    }
                    "openInstallSettings" -> result.success(openInstallSettings())
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        val packageName = call.argument<String>("package")
                        result.success(url != null && openUrl(url, packageName))
                    }
                    "pickImage" -> pickImage(result)
                    "exportText" -> {
                        val filename = call.argument<String>("filename")
                        val content = call.argument<String>("content")
                        if (filename.isNullOrEmpty() || content == null) {
                            result.success("error:missing")
                        } else {
                            exportText(filename, content, result)
                        }
                    }
                    "importText" -> importText(result)
                    "saveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val filename = call.argument<String>("filename")
                        if (bytes == null || bytes.isEmpty() || filename.isNullOrEmpty()) {
                            result.success("error:missing")
                        } else {
                            saveImage(bytes, filename, result)
                        }
                    }
                    "saveFile" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val filename = call.argument<String>("filename")
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        if (bytes == null || bytes.isEmpty() || filename.isNullOrEmpty()) {
                            result.success("error:missing")
                        } else {
                            saveFile(bytes, filename, mime, result)
                        }
                    }
                    "saveFilePath" -> {
                        val path = call.argument<String>("path")
                        val filename = call.argument<String>("filename")
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        if (path.isNullOrEmpty() || filename.isNullOrEmpty()) {
                            result.success("error:missing")
                        } else {
                            saveFilePath(path, filename, mime, result)
                        }
                    }
                    "calendarSync" -> {
                        val json = call.argument<String>("json") ?: "[]"
                        // ContentResolver 的全量读写放到后台线程，结果回主线程。
                        Thread {
                            val value = try {
                                CalendarReminderScheduler.sync(applicationContext, json)
                            } catch (_: Exception) {
                                CalendarReminderScheduler.RESULT_ERROR
                            }
                            runOnUiThread { result.success(value) }
                        }.start()
                    }
                    "calendarPermission" -> {
                        result.success(CalendarReminderScheduler.hasPermission(this))
                    }
                    "calendarRequestPermission" -> requestCalendarPermission(result)
                    "calendarOpenSettings" -> result.success(openAppSettings())
                    "deviceId" -> result.success(deviceId())
                    else -> result.notImplemented()
                }
            }
    }

    // ---------- 日历提醒权限 ----------

    private fun requestCalendarPermission(result: MethodChannel.Result) {
        if (CalendarReminderScheduler.hasPermission(this)) {
            result.success("granted")
            return
        }
        if (pendingCalendarResult != null) {
            result.success("busy")
            return
        }
        pendingCalendarResult = result
        requestPermissions(
            arrayOf(
                Manifest.permission.READ_CALENDAR,
                Manifest.permission.WRITE_CALENDAR,
            ),
            calendarPermissionRequest,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != calendarPermissionRequest) return
        val result = pendingCalendarResult
        pendingCalendarResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED } &&
            CalendarReminderScheduler.hasPermission(this)
        result?.success(if (granted) "granted" else "denied")
    }

    // 账号绑定用的设备号：同一台手机重装后保持不变。
    // 必须继续用 ANDROID_ID：2.0.1 及以前绑定的都是它，换成别的值会让老账号全部登不进。
    private fun deviceId(): String {
        return try {
            Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID) ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun openAppSettings(): Boolean {
        return try {
            startActivity(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    /** 把下载好的 APK 交给系统安装器。 */
    private fun installApk(path: String): String {
        val file = File(path)
        if (!file.exists()) return "missing"

        val uri: Uri = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (e: Exception) {
            return "error:${e.message}"
        }

        val base = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
        }

        // 小米 / HyperOS：优先交给“应用包管理组件”，能绕开普通安装来源权限的坑。
        try {
            startActivity(Intent(base).setPackage("com.miui.packageinstaller"))
            return "ok_miui"
        } catch (_: ActivityNotFoundException) {
        } catch (_: SecurityException) {
        } catch (_: Exception) {
        }

        return try {
            startActivity(base)
            "ok"
        } catch (_: ActivityNotFoundException) {
            "no_handler"
        } catch (_: SecurityException) {
            "need_permission"
        } catch (e: Exception) {
            "error:${e.message}"
        }
    }

    private fun openInstallSettings(): Boolean {
        return try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                )
            } else {
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName")
                )
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun openUrl(url: String, packageName: String? = null): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (!packageName.isNullOrEmpty()) intent.setPackage(packageName)
            startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun pickImage(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.success(null)
            return
        }
        pendingPickResult = result
        // 用 GET_CONTENT 而不是 OPEN_DOCUMENT：系统相册/图片选择器点一下就选中，
        // 不会停在 DocumentsUI 里只能预览。
        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, pickImageRequest)
        } catch (e: Exception) {
            pendingPickResult = null
            result.error("pick", e.message ?: "无法打开文件选择器", null)
        }
    }

    private fun decodeAndCompress(uri: Uri): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, bounds)
        }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        val limit = 5 * 1024 * 1024
        if (bounds.outMimeType in setOf("image/jpeg", "image/png", "image/webp")) {
            contentResolver.openInputStream(uri)?.use { input ->
                val original = ByteArrayOutputStream()
                val buffer = ByteArray(65536)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) return original.toByteArray()
                    if (original.size() + n > limit) break
                    original.write(buffer, 0, n)
                }
            }
        }

        var sample = 1
        val maxPixels = minOf(16_000_000L, Runtime.getRuntime().maxMemory() / 24)
        while (bounds.outWidth.toLong() / sample * (bounds.outHeight / sample) > maxPixels ||
            maxOf(bounds.outWidth, bounds.outHeight) / sample > 16384
        ) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val image = contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, opts)
        } ?: return null

        var bmp = rotateByExif(image, exifOrientation(uri))
        val out = object : ByteArrayOutputStream() {
            override fun write(bytes: ByteArray, offset: Int, length: Int) {
                if (size() <= limit) super.write(bytes, offset, length)
            }
        }
        try {
            while (true) {
                val format = if (bmp.hasAlpha()) {
                    @Suppress("DEPRECATION")
                    Bitmap.CompressFormat.WEBP
                } else Bitmap.CompressFormat.JPEG
                for (quality in intArrayOf(96, 92, 88, 84, 80)) {
                    out.reset()
                    if (!bmp.compress(format, quality, out)) return null
                    if (out.size() in 1..limit) return out.toByteArray()
                }
                val w = (bmp.width * 0.85).toInt().coerceAtLeast(1)
                val h = (bmp.height * 0.85).toInt().coerceAtLeast(1)
                if (w == bmp.width && h == bmp.height) return null
                val scaled = Bitmap.createScaledBitmap(bmp, w, h, true)
                bmp.recycle()
                bmp = scaled
            }
        } finally {
            bmp.recycle()
        }
    }

    private fun exifOrientation(uri: Uri): Int {
        return try {
            contentResolver.openInputStream(uri)?.use {
                ExifInterface(it).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL
                )
            } ?: ExifInterface.ORIENTATION_NORMAL
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
    }

    private fun rotateByExif(src: Bitmap, orientation: Int): Bitmap {
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                m.postRotate(90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                m.postRotate(270f)
                m.postScale(-1f, 1f)
            }
            else -> return src
        }
        return try {
            val out = Bitmap.createBitmap(src, 0, 0, src.width, src.height, m, true)
            if (out !== src) src.recycle()
            out
        } catch (_: Exception) {
            src
        }
    }

    // ---------- 文本导出 / 导入（系统文件选择器，不需要存储权限） ----------

    private fun exportText(filename: String, content: String, result: MethodChannel.Result) {
        if (pendingExportResult != null) {
            result.success("error:busy")
            return
        }
        pendingExportResult = result
        pendingExportContent = content
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "text/plain"
            putExtra(Intent.EXTRA_TITLE, filename)
        }
        try {
            startActivityForResult(intent, exportTextRequest)
        } catch (e: Exception) {
            pendingExportResult = null
            pendingExportContent = null
            result.success("error:${e.message}")
        }
    }

    // ---------- 图片保存到本地（系统文件选择器，不需要存储权限） ----------

    private fun saveImage(bytes: ByteArray, filename: String, result: MethodChannel.Result) {
        val mime = when {
            filename.endsWith(".png", ignoreCase = true) -> "image/png"
            filename.endsWith(".webp", ignoreCase = true) -> "image/webp"
            else -> "image/jpeg"
        }
        saveFile(bytes, filename, mime, result)
    }

    private fun saveFile(
        bytes: ByteArray,
        filename: String,
        mime: String,
        result: MethodChannel.Result,
    ) {
        if (pendingSaveResult != null) {
            result.success("error:busy")
            return
        }
        pendingSaveResult = result
        pendingSaveBytes = bytes
        pendingSavePath = null
        launchSaveDocument(filename, mime, result)
    }

    private fun saveFilePath(
        path: String,
        filename: String,
        mime: String,
        result: MethodChannel.Result,
    ) {
        val file = File(path)
        if (!file.exists()) {
            result.success("error:missing")
            return
        }
        if (pendingSaveResult != null) {
            result.success("error:busy")
            return
        }
        pendingSaveResult = result
        pendingSaveBytes = null
        pendingSavePath = path
        launchSaveDocument(filename, mime, result)
    }

    private fun launchSaveDocument(
        filename: String,
        mime: String,
        result: MethodChannel.Result,
    ) {
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, filename)
        }
        try {
            startActivityForResult(intent, saveImageRequest)
        } catch (e: Exception) {
            pendingSaveResult = null
            pendingSaveBytes = null
            pendingSavePath = null
            result.success("error:${e.message}")
        }
    }

    private fun importText(result: MethodChannel.Result) {
        if (pendingImportResult != null) {
            result.success(null)
            return
        }
        pendingImportResult = result
        // 文本导入也走 GET_CONTENT，文件管理器/网盘里点一下就能选。
        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "text/plain"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, importTextRequest)
        } catch (e: Exception) {
            pendingImportResult = null
            result.error("read", e.message ?: "无法打开文件选择器", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (::attachments.isInitialized) attachments.handleResult(requestCode, resultCode, data)
        when (requestCode) {
            pickImageRequest -> {
                val result = pendingPickResult ?: return
                pendingPickResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(null)
                    return
                }
                Thread {
                    try {
                        val bytes = decodeAndCompress(uri)
                        runOnUiThread {
                            if (bytes != null) {
                                result.success(bytes)
                            } else {
                                result.error("pick", "图片读取失败", null)
                            }
                        }
                    } catch (_: OutOfMemoryError) {
                        runOnUiThread { result.error("pick", "图片过大", null) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("pick", e.message ?: "图片读取失败", null) }
                    }
                }.start()
            }

            exportTextRequest -> {
                val result = pendingExportResult ?: return
                pendingExportResult = null
                val content = pendingExportContent ?: ""
                pendingExportContent = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success("cancelled")
                    return
                }
                Thread {
                    try {
                        contentResolver.openOutputStream(uri)?.use { out ->
                            out.write(content.toByteArray(Charsets.UTF_8))
                            out.flush()
                        } ?: throw IllegalStateException("无法写入文件")
                        runOnUiThread { result.success("ok") }
                    } catch (e: Exception) {
                        runOnUiThread { result.success("error:${e.message}") }
                    }
                }.start()
            }

            saveImageRequest -> {
                val result = pendingSaveResult ?: return
                pendingSaveResult = null
                val bytes = pendingSaveBytes
                val path = pendingSavePath
                pendingSaveBytes = null
                pendingSavePath = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null ||
                    (bytes == null && path == null)
                ) {
                    result.success("cancelled")
                    return
                }
                Thread {
                    try {
                        contentResolver.openOutputStream(uri)?.use { out ->
                            if (bytes != null) {
                                out.write(bytes)
                            } else {
                                File(path!!).inputStream().use { input ->
                                    input.copyTo(out)
                                }
                            }
                            out.flush()
                        } ?: throw IllegalStateException("无法写入文件")
                        runOnUiThread { result.success("ok") }
                    } catch (e: Exception) {
                        runOnUiThread { result.success("error:${e.message}") }
                    }
                }.start()
            }

            importTextRequest -> {
                val result = pendingImportResult ?: return
                pendingImportResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(null)
                    return
                }
                Thread {
                    try {
                        val text = readText(uri)
                        runOnUiThread { result.success(text) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("read", e.message ?: "读取文件失败", null) }
                    }
                }.start()
            }
        }
    }

    private fun readText(uri: Uri): String {
        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw IllegalStateException("无法读取文件")
        if (bytes.size > 4 * 1024 * 1024) throw IllegalStateException("文件太大")
        var text = String(bytes, Charsets.UTF_8)
        // 有些电脑导出的 txt 是 GBK，UTF-8 解出来会有替换字符，退回 GBK 再试。
        if (text.contains('\uFFFD')) {
            val gbk = String(bytes, Charset.forName("GBK"))
            if (!gbk.contains('\uFFFD')) text = gbk
        }
        return text.removePrefix("\uFEFF")
    }
}
