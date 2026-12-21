package com.clara.miaugic

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.URI
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

internal class ApkUpdate(private val activity: MainActivity) {
    private var channel: MethodChannel? = null
    private var downloading = false

    fun attach(engine: FlutterEngine) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miaugic/apk_update")
        channel?.setMethodCallHandler { call, result ->
            if (call.method != "download") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (downloading || activity.packageName != "com.clara.miaugic.privatebeta") {
                result.error("unavailable", null, null)
                return@setMethodCallHandler
            }
            val origin = call.argument<String>("origin")
            val token = call.argument<String>("token")
            val key = call.argument<String>("key")
            val version = call.argument<String>("version")
            val code = call.argument<Int>("code")
            if (origin == null || token.isNullOrBlank() || key.isNullOrBlank() ||
                version == null || !VERSION.matches(version) || code == null || code <= 0
            ) {
                result.error("unavailable", null, null)
                return@setMethodCallHandler
            }
            if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
                result.success("permission")
                runCatching {
                    activity.startActivity(
                        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")),
                    )
                }
                return@setMethodCallHandler
            }
            downloading = true
            Thread {
                val file = runCatching { download(origin, token, key, version, code) }
                activity.runOnUiThread {
                    downloading = false
                    if (channel == null || activity.isFinishing || activity.isDestroyed) return@runOnUiThread
                    file.fold(
                        onSuccess = {
                            val install = runCatching {
                                val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", it)
                                activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                })
                            }
                            if (install.isSuccess) result.success("installer")
                            else result.error("installer", null, null)
                        },
                        onFailure = {
                            result.error(if (it is NotEntitled) "not_entitled" else "download_failed", null, null)
                        },
                    )
                }
            }.start()
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun download(origin: String, token: String, key: String, version: String, code: Int): File {
        val project = URI(origin)
        check(project.scheme == "https" && project.port == -1 && project.rawUserInfo == null &&
            project.rawQuery == null && project.rawFragment == null &&
            project.rawPath in setOf("", "/") && PROJECT.matches(project.host ?: ""))
        val endpoint = project.resolve("/functions/v1/miaugic-private-update?tag=v$version")
        val connection = endpoint.toURL().openConnection() as HttpsURLConnection
        val directory = File(activity.cacheDir, "apk-update")
        check(directory.isDirectory || directory.mkdir())
        val temporary = File.createTempFile("miaugic-", ".apk", directory)
        var verified = false
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 10_000
            connection.readTimeout = 20_000
            connection.setRequestProperty("Authorization", "Bearer $token")
            connection.setRequestProperty("apikey", key)
            connection.setRequestProperty("Accept", "application/vnd.android.package-archive")
            when (connection.responseCode) {
                401, 403 -> throw NotEntitled()
                200 -> Unit
                else -> error("Unavailable")
            }
            val expected = connection.getHeaderField("X-Miaugic-SHA256") ?: error("Missing digest")
            check(DIGEST.matches(expected))
            val size = connection.getHeaderField("Content-Length")?.toLongOrNull()
            check(size == null || size in 1..MAX_APK)
            val hash = MessageDigest.getInstance("SHA-256")
            val deadline = android.os.SystemClock.elapsedRealtime() + 300_000
            var bytes = 0L
            var reported = -1
            connection.inputStream.use { source ->
                temporary.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = source.read(buffer)
                        if (read < 0) break
                        bytes += read
                        check(bytes <= MAX_APK && (size == null || bytes <= size))
                        check(android.os.SystemClock.elapsedRealtime() <= deadline)
                        output.write(buffer, 0, read)
                        hash.update(buffer, 0, read)
                        val percent = if (size == null) -1 else (bytes * 100 / size).toInt()
                        if (percent != reported) {
                            reported = percent
                            activity.runOnUiThread { channel?.invokeMethod("progress", percent) }
                        }
                    }
                }
            }
            check(bytes > 0 && (size == null || bytes == size))
            check(hash.digest().joinToString("") { "%02x".format(it) } == expected)
            verifyPackage(temporary, version, code)
            directory.listFiles()?.filter { it != temporary }?.forEach { it.delete() }
            verified = true
            return temporary
        } finally {
            connection.disconnect()
            if (!verified) temporary.delete()
        }
    }

    @Suppress("DEPRECATION")
    private fun verifyPackage(apk: File, version: String, code: Int) {
        val manager = activity.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
        else PackageManager.GET_SIGNATURES
        val installed = manager.getPackageInfo(activity.packageName, flags)
        val candidate = manager.getPackageArchiveInfo(apk.absolutePath, flags) ?: error("Invalid APK")
        fun versionCode(info: PackageInfo) =
            if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
        check(candidate.packageName == activity.packageName && candidate.versionName == version &&
            versionCode(candidate) == code.toLong() && versionCode(candidate) > versionCode(installed))
        fun signers(info: PackageInfo) =
            (if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners
            else info.signatures)?.map { it.toCharsString() }?.toSet().orEmpty()
        val expected = signers(installed)
        check(expected.isNotEmpty() && expected == signers(candidate))
    }

    private class NotEntitled : IllegalStateException()

    companion object {
        private const val MAX_APK = 220L * 1024 * 1024
        private val PROJECT = Regex("[a-z0-9]+\\.supabase\\.co")
        private val VERSION = Regex("(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)")
        private val DIGEST = Regex("[a-f0-9]{64}")
    }
}
