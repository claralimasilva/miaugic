package com.clara.miaugic

import android.net.Uri
import android.os.ParcelFileDescriptor
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileNotFoundException

/** Dedicated, non-exported read-only provider for one temporary clipboard PNG. */
class CardClipboardProvider : FileProvider() {
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val app = context ?: throw FileNotFoundException("No context.")
        val parts = uri.pathSegments
        if (mode != "r" ||
            uri.scheme != "content" ||
            uri.authority != "${app.packageName}.cardclipboard" ||
            parts.size != 2 ||
            parts[0] != CardClipboardPolicy.ROOT_NAME ||
            !CardClipboardPolicy.namePattern.matches(parts[1])
        ) throw FileNotFoundException("Invalid clipboard URI.")
        val file = File(File(app.cacheDir, CardClipboardPolicy.DIRECTORY), parts[1])
        if (!file.isFile || !CardClipboardPolicy.fresh(file.lastModified(), System.currentTimeMillis())) {
            throw FileNotFoundException("Clipboard image expired.")
        }
        return super.openFile(uri, mode)
            ?: throw FileNotFoundException("Clipboard image unavailable.")
    }
}
