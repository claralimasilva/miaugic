package com.clara.miaugic

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.MediaStore
import androidx.core.content.FileProvider
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class CardScannerProvider : FileProvider()

/** Explicit external camera capture. Only bounded candidate strings cross the channel. */
class CardScanner(private val activity: Activity) {
    private companion object {
        const val REQUEST = 7904
        const val MAX_BYTES = 24L * 1024 * 1024
        const val MAX_EDGE = 2048
        const val MAX_PIXELS = 100_000_000L
        const val FLAGS = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    }

    private var channel: MethodChannel? = null
    private var pending: MethodChannel.Result? = null
    private var photo: File? = null
    private var uri: Uri? = null
    private var capturing = false
    private val directory get() = File(activity.cacheDir, "miaugic-card-scan")

    fun attach(engine: FlutterEngine) {
        // Recover orphaned temporary captures if Android killed the old process.
        directory.listFiles()?.forEach { if (it.isFile && it.name.startsWith("card-")) it.delete() }
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miaugic/card_scanner")
        channel?.setMethodCallHandler { call, result ->
            if (call.method != "capture") {
                result.notImplemented()
            } else if (pending != null) {
                result.error("busy", "Scanner ocupado.", null)
            } else {
                capture(result)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun capture(result: MethodChannel.Result) {
        pending = result
        try {
            if (!directory.isDirectory && !directory.mkdirs()) error("cache")
            val file = File.createTempFile("card-", ".jpg", directory)
            photo = file
            val output = FileProvider.getUriForFile(activity, "${activity.packageName}.cardscanner", file)
            uri = output
            capturing = true
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, output)
                clipData = ClipData.newRawUri("card", output)
                addFlags(FLAGS)
            }
            activity.startActivityForResult(intent, REQUEST)
        } catch (_: Exception) {
            finish(result, null, "camera")
        }
    }

    fun complete(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val result = pending ?: return true
        if (!capturing) return true
        capturing = false
        revoke()
        val file = photo
        if (resultCode != Activity.RESULT_OK) {
            finish(result, null)
            return true
        }
        // Some camera apps return a bounded bitmap instead of writing EXTRA_OUTPUT.
        // Only accept the in-memory bitmap, never a caller-provided URI or path.
        val thumbnail = returnedThumbnail(data)
        Thread {
            val decoded = try { file?.let(::decode) } catch (_: Exception) { null }
            val bitmap = decoded ?: thumbnail
            if (decoded != null && thumbnail != null && thumbnail !== decoded) {
                thumbnail.recycle()
            }
            activity.runOnUiThread {
                if (pending !== result) {
                    bitmap?.recycle()
                } else if (bitmap == null) {
                    finish(result, null, "image")
                } else {
                    recognize(result, bitmap)
                }
            }
        }.start()
        return true
    }

    @Suppress("DEPRECATION")
    private fun returnedThumbnail(data: Intent?): Bitmap? {
        val bitmap = try { data?.extras?.get("data") as? Bitmap } catch (_: Exception) { null }
        if (bitmap == null || bitmap.isRecycled) return null
        if (bitmap.width !in 1..MAX_EDGE || bitmap.height !in 1..MAX_EDGE) {
            bitmap.recycle()
            return null
        }
        return bitmap
    }

    private fun decode(file: File): Bitmap? {
        if (file.length() !in 1L..MAX_BYTES) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        val w = bounds.outWidth
        val h = bounds.outHeight
        if (w <= 0 || h <= 0 || w.toLong() * h > MAX_PIXELS) return null
        var sample = 1
        while (maxOf(w, h) / sample > MAX_EDGE) sample *= 2
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val original = BitmapFactory.decodeFile(file.path, options) ?: return null
        val orientation = try {
            ExifInterface(file.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { matrix.setRotate(90f); matrix.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> { matrix.setRotate(-90f); matrix.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
        }
        return try {
            if (matrix.isIdentity) original else
                Bitmap.createBitmap(original, 0, 0, original.width, original.height, matrix, true)
                    .also { if (it !== original) original.recycle() }
        } catch (_: Exception) {
            original.recycle()
            null
        }
    }

    private fun recognize(result: MethodChannel.Result, bitmap: Bitmap) {
        val recognizer = try {
            TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        } catch (_: Exception) {
            bitmap.recycle()
            finish(result, null, "recognition")
            return
        }
        try {
            recognizer.process(InputImage.fromBitmap(bitmap, 0))
                .addOnSuccessListener { text ->
                    // The title is generally near the top-left of the card.
                    // Prefer plausible title lines over mana costs, stats, or
                    // copyright footers while still keeping a fallback so a
                    // valid short name is never silently discarded.
                    val rawLines = text.textBlocks.flatMap { it.lines }
                        .mapNotNull { line ->
                            val clean = line.text.trim()
                                .replace(Regex("\\s+"), " ")
                            if (clean.length in 2..80 && clean.any(Char::isLetter)) {
                                line to clean
                            } else {
                                null
                            }
                        }
                    val imageHeight = maxOf(bitmap.height, 1)
                    val topBand = (imageHeight * 0.35f).toInt()
                    fun isLikelyNoise(value: String): Boolean {
                        val lower = value.lowercase()
                        if (lower.contains("©") || lower.contains("wizards of the coast")) {
                            return true
                        }
                        if (Regex("^[0-9wubrgxcs/\\s+−-]+$", RegexOption.IGNORE_CASE).matches(value)) {
                            return true
                        }
                        return value.count(Char::isLetter) < 2
                    }
                    val ranked = rawLines.sortedWith(
                        compareBy<Pair<com.google.mlkit.vision.text.Text.Line, String>>(
                            { isLikelyNoise(it.second) },
                            { (it.first.boundingBox?.top ?: Int.MAX_VALUE) > topBand },
                            { (it.first.boundingBox?.top ?: Int.MAX_VALUE) / 48 },
                            { it.first.boundingBox?.left ?: Int.MAX_VALUE },
                        )
                    )
                    val filtered = ranked.map { it.second }
                        .filterNot(::isLikelyNoise)
                        .distinct()
                    val fallback = ranked.map { it.second }.distinct()
                    val candidates = (if (filtered.isNotEmpty()) filtered else fallback).take(6)
                    finish(result, candidates)
                }
                .addOnFailureListener { finish(result, null, "recognition") }
                .addOnCanceledListener { finish(result, null) }
                .addOnCompleteListener {
                    recognizer.close()
                    bitmap.recycle()
                }
        } catch (_: Exception) {
            recognizer.close()
            bitmap.recycle()
            finish(result, null, "recognition")
        }
    }

    private fun revoke() {
        uri?.let { runCatching { activity.revokeUriPermission(it, FLAGS) } }
        uri = null
    }

    private fun finish(result: MethodChannel.Result, candidates: List<String>?, failure: String? = null) {
        if (pending !== result) return
        pending = null
        capturing = false
        revoke()
        photo?.delete()
        photo = null
        if (failure == null) result.success(candidates)
        else result.error(failure, "Não foi possível reconhecer a carta.", null)
    }

    fun detach() {
        pending?.let { finish(it, null) }
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
