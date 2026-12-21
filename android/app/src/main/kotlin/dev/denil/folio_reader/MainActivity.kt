package dev.denil.folio_reader

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "dev.denil.folio_reader/pdf"
    private val storageChannelName = "dev.denil.folio_reader/storage"
    private val pdfExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, storageChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasAllFilesAccess" -> {
                    val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        Environment.isExternalStorageManager()
                    } else {
                        true
                    }
                    result.success(granted)
                }
                "requestAllFilesAccess" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && !Environment.isExternalStorageManager()) {
                        try {
                            val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                                data = Uri.parse("package:$packageName")
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            val intent = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                            startActivity(intent)
                            result.success(true)
                        }
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "getPageCount" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("ARG_ERROR", "Missing path", null)
                        return@setMethodCallHandler
                    }
                    pdfExecutor.execute {
                        try {
                            val file = File(path)
                            val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                            pfd.use { descriptor ->
                                PdfRenderer(descriptor).use { renderer ->
                                    val count = renderer.pageCount
                                    runOnUiThread { result.success(count) }
                                }
                            }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("PDF_ERROR", e.message, null) }
                        }
                    }
                }
                "renderPage" -> {
                    val path = call.argument<String>("path")
                    val pageIndex = call.argument<Int>("pageIndex") ?: 0
                    val targetWidth = call.argument<Int>("width") ?: 1200
                    if (path == null) {
                        result.error("ARG_ERROR", "Missing path", null)
                        return@setMethodCallHandler
                    }
                    pdfExecutor.execute {
                        try {
                            val bytes = renderPdfPageBytes(path, pageIndex, targetWidth)
                            runOnUiThread { result.success(bytes) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("PDF_ERROR", e.message, null) }
                        }
                    }
                }
                "renderCover" -> {
                    val path = call.argument<String>("path")
                    val outputPath = call.argument<String>("outputPath")
                    val targetWidth = call.argument<Int>("width") ?: 480
                    if (path == null || outputPath == null) {
                        result.error("ARG_ERROR", "Missing path or outputPath", null)
                        return@setMethodCallHandler
                    }
                    pdfExecutor.execute {
                        try {
                            val bytes = renderPdfPageBytes(path, 0, targetWidth)
                            val outFile = File(outputPath)
                            outFile.parentFile?.mkdirs()
                            FileOutputStream(outFile).use { it.write(bytes) }
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread { result.success(false) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun renderPdfPageBytes(path: String, pageIndex: Int, targetWidth: Int): ByteArray {
        val file = File(path)
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        pfd.use { descriptor ->
            PdfRenderer(descriptor).use { renderer ->
                val safeIndex = pageIndex.coerceIn(0, (renderer.pageCount - 1).coerceAtLeast(0))
                renderer.openPage(safeIndex).use { page ->
                    val ratio = page.height.toFloat() / page.width.toFloat().coerceAtLeast(1f)
                    val width = targetWidth.coerceAtLeast(200)
                    val height = (width * ratio).toInt().coerceAtLeast(200)
                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    val canvas = Canvas(bitmap)
                    canvas.drawColor(Color.WHITE)
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val stream = ByteArrayOutputStream()
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 88, stream)
                    bitmap.recycle()
                    return stream.toByteArray()
                }
            }
        }
    }
}
