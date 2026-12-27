package com.clara.miaugic

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

internal class CardClipboard(private val activity: MainActivity) {
    private var channel: MethodChannel? = null
    private var worker: ExecutorService? = null
    private var generation = 0
    private var busy = false
    private val directory get() = File(activity.cacheDir, CardClipboardPolicy.DIRECTORY)
    private val authority get() = "${activity.packageName}.cardclipboard"

    fun attach(engine: FlutterEngine) {
        val current = ++generation
        val executor = Executors.newSingleThreadExecutor()
        worker = executor
        executor.execute { purgeExpired() }
        channel = MethodChannel(
            engine.dartExecutor.binaryMessenger,
            "com.clara.miaugic/card_clipboard",
        ).also { messenger ->
            messenger.setMethodCallHandler { call, result ->
                if (call.method != "copyPng") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.arguments as? ByteArray
                if (bytes == null || bytes.size !in 45..CardClipboardPolicy.MAX_BYTES) {
                    result.error("invalid_image", "Invalid PNG bytes.", null)
                    return@setMethodCallHandler
                }
                if (busy || !activity.hasWindowFocus()) {
                    result.error("clipboard_unavailable", "Clipboard unavailable.", null)
                    return@setMethodCallHandler
                }
                busy = true
                executor.execute {
                    val file = runCatching { stage(bytes) }.getOrNull()
                    activity.runOnUiThread {
                        if (generation != current) {
                            file?.delete()
                            return@runOnUiThread
                        }
                        busy = false
                        if (file == null || !activity.hasWindowFocus() || activity.isFinishing) {
                            file?.delete()
                            result.error("clipboard_unavailable", "Image unavailable.", null)
                            return@runOnUiThread
                        }
                        val copied = runCatching {
                            val uri = FileProvider.getUriForFile(activity, authority, file)
                            val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE)
                                as ClipboardManager
                            clipboard.setPrimaryClip(
                                ClipData.newUri(activity.contentResolver, "Carta Miaugic", uri),
                            )
                        }.isSuccess
                        if (!copied) {
                            file.delete()
                            result.error("clipboard_unavailable", "Could not copy image.", null)
                        } else {
                            // ClipboardService supplies only a temporary read grant
                            // to a receiver. Never enumerate or grant to other apps.
                            // Keep the most recent file until the next successful copy.
                            removeOtherFiles(file)
                            result.success(null)
                        }
                    }
                }
            }
        }
    }

    fun detach() {
        generation++
        busy = false
        channel?.setMethodCallHandler(null)
        channel = null
        worker?.shutdownNow()
        worker = null
    }

    private fun stage(bytes: ByteArray): File {
        val dimensions = CardClipboardPolicy.dimensions(bytes)
            ?: throw IllegalArgumentException("Invalid PNG header.")
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        require(options.outMimeType == "image/png" &&
            options.outWidth == dimensions.first && options.outHeight == dimensions.second)
        val bitmap = BitmapFactory.decodeByteArray(
            bytes, 0, bytes.size,
            BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 },
        ) ?: throw IllegalArgumentException("Invalid PNG pixels.")
        try {
            require(bitmap.width == dimensions.first && bitmap.height == dimensions.second)
        } finally {
            bitmap.recycle()
        }
        if (!directory.isDirectory && !directory.mkdirs()) error("Private cache unavailable.")
        purgeExpired()
        // If deletion was unsuccessful previously, do not keep accumulating files.
        require(managedFiles().size <= 1)
        val file = File(directory, "card-${UUID.randomUUID()}.png")
        check(file.createNewFile())
        try {
            FileOutputStream(file).use { it.write(bytes) }
            return file
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    private fun managedFiles(): List<File> = directory.listFiles()
        ?.filter { CardClipboardPolicy.namePattern.matches(it.name) }
        ?: emptyList()

    private fun purgeExpired() {
        val now = System.currentTimeMillis()
        for (file in managedFiles()) {
            if (!CardClipboardPolicy.fresh(file.lastModified(), now)) remove(file)
        }
    }

    private fun removeOtherFiles(keep: File) {
        for (file in managedFiles()) {
            if (file != keep) remove(file)
        }
    }

    private fun remove(file: File) {
        runCatching {
            val uri = FileProvider.getUriForFile(activity, authority, file)
            activity.revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        file.delete()
    }
}
