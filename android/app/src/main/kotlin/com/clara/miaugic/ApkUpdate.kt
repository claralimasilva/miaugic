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
import org.json.JSONObject
import java.io.ByteArrayOutputStream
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
            val version = call.argument<String>("version")
            val code = call.argument<Int>("code")
            if (version == null || !VERSION.matches(version) || code == null || code <= 0) {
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
                val file = runCatching { download(version, code) }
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
                            result.error("download_failed", null, null)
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

    private fun connect(uri: URI): HttpsURLConnection =
        (uri.toURL().openConnection() as HttpsURLConnection).apply {
            instanceFollowRedirects = false
            connectTimeout = 10_000
            readTimeout = 20_000
            setRequestProperty("User-Agent", "Miaugic-Android-Updater")
            setRequestProperty("Accept-Encoding", "identity")
        }

    private data class Asset(val url: URI, val digest: String, val size: Long)

    private fun releaseAsset(version: String): Asset {
        val tag = "v$version"
        val connection = connect(URI("https://api.github.com/repos/claralimasilva/miaugic-downloads/releases/tags/$tag"))
        try {
            connection.setRequestProperty("Accept", "application/vnd.github+json")
            check(connection.responseCode == 200)
            val bytes = ByteArrayOutputStream()
            connection.inputStream.use { input ->
                val buffer = ByteArray(8192)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    check(bytes.size() + count <= 128 * 1024)
                    bytes.write(buffer, 0, count)
                }
            }
            val release = JSONObject(bytes.toString("UTF-8"))
            check(release.getString("tag_name") == tag && !release.getBoolean("draft") &&
                !release.getBoolean("prerelease"))
            val assets = release.getJSONArray("assets")
            val entries = (0 until assets.length()).map { assets.getJSONObject(it) }
            val selected = selectApkAsset(tag, Build.SUPPORTED_ABIS.asList(), entries.map { it.optString("name") })
            val asset = entries[selected]
            val name = asset.getString("name")
            val expectedUrl = URI("https://github.com/claralimasilva/miaugic-downloads/releases/download/$tag/$name")
            check(asset.getString("state") == "uploaded" && asset.getString("browser_download_url") == expectedUrl.toString())
            val digest = asset.getString("digest")
            check(digest.startsWith("sha256:") && DIGEST.matches(digest.removePrefix("sha256:")))
            val size = asset.getLong("size")
            check(size in 1..MAX_APK)
            return Asset(expectedUrl, digest.removePrefix("sha256:"), size)
        } finally {
            connection.disconnect()
        }
    }

    // Only the canonical release URL and GitHub's asset CDN can supply bytes.
    private fun assetConnection(asset: Asset): HttpsURLConnection {
        var url = asset.url
        repeat(4) {
            val connection = connect(url)
            var keep = false
            try {
                val status = connection.responseCode
                if (status == 200) {
                    keep = true
                    return connection
                }
                check(status in setOf(301, 302, 303, 307, 308))
                val next = url.resolve(connection.getHeaderField("Location") ?: error("Missing redirect"))
                check(next.scheme == "https" && next.port == -1 && next.rawUserInfo == null &&
                    next.rawFragment == null &&
                    next.host in setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com"))
                url = next
            } finally {
                if (!keep) connection.disconnect()
            }
        }
        error("Too many redirects")
    }

    private fun download(version: String, code: Int): File {
        val asset = releaseAsset(version)
        val directory = File(activity.cacheDir, "apk-update")
        check(directory.isDirectory || directory.mkdir())
        val temporary = File.createTempFile("miaugic-", ".apk", directory)
        var verified = false
        var activeConnection: HttpsURLConnection? = null
        try {
            val connection = assetConnection(asset)
            activeConnection = connection
            val size = asset.size
            check(connection.getHeaderField("Content-Length")?.toLong() in setOf(null, size))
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
                        check(bytes <= MAX_APK && bytes <= size)
                        check(android.os.SystemClock.elapsedRealtime() <= deadline)
                        output.write(buffer, 0, read)
                        hash.update(buffer, 0, read)
                        val percent = (bytes * 100 / size).toInt()
                        if (percent != reported) {
                            reported = percent
                            activity.runOnUiThread { channel?.invokeMethod("progress", percent) }
                        }
                    }
                }
            }
            check(bytes == size)
            check(hash.digest().joinToString("") { "%02x".format(it) } == asset.digest)
            verifyPackage(temporary, version, code)
            directory.listFiles()?.filter { it != temporary }?.forEach { it.delete() }
            verified = true
            return temporary
        } finally {
            activeConnection?.disconnect()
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

    companion object {
        private const val MAX_APK = 220L * 1024 * 1024
        private val VERSION = Regex("(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)")
        private val DIGEST = Regex("[a-f0-9]{64}")
    }
}
