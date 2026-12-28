package com.clara.miaugic

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

internal class ResultsBackup(private val activity: FlutterActivity) {
    private data class Pending(val bytes: ByteArray, val reply: MethodChannel.Result)

    private var pending: Pending? = null
    private var channel: MethodChannel? = null

    fun attach(engine: FlutterEngine) {
        channel = MethodChannel(
            engine.dartExecutor.binaryMessenger,
            "com.clara.miaugic/results_backup",
        ).also { channel ->
            channel.setMethodCallHandler { call, reply ->
                val (title, mime, limit) = when (call.method) {
                    "createDocument" -> Triple("miaugic-vitorias.json", "application/json", 2 * 1024 * 1024)
                    "createDeckJson" -> Triple("miaugic-decks.json", "application/json", 8 * 1024 * 1024)
                    "createDeckTxt" -> Triple("miaugic-deck.txt", "text/plain", 192003)
                    else -> {
                        reply.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                val bytes = (call.arguments as? String)?.toByteArray(Charsets.UTF_8)
                if (bytes == null || bytes.size > limit) {
                    reply.error("invalid_backup", "Invalid backup size.", null)
                    return@setMethodCallHandler
                }
                if (pending != null) {
                    reply.error("busy", "A file picker is already open.", null)
                    return@setMethodCallHandler
                }
                pending = Pending(bytes, reply)
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = mime
                    putExtra(Intent.EXTRA_TITLE, title)
                }
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, request)
                } catch (_: Exception) {
                    pending = null
                    reply.error("file_picker_unavailable", "Could not open picker.", null)
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        pending?.reply?.success(false)
        pending = null
    }

    fun complete(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != request) return false
        val work = pending ?: return true
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            work.reply.success(false)
            return true
        }
        Thread {
            try {
                val output = activity.contentResolver.openOutputStream(uri)
                    ?: throw java.io.IOException("Document is not writable")
                output.use { it.write(work.bytes) }
                activity.runOnUiThread { work.reply.success(true) }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    work.reply.error("write_failed", "Could not save document.", null)
                }
            }
        }.start()
        return true
    }

    private companion object {
        const val request = 0x4D55
    }
}
