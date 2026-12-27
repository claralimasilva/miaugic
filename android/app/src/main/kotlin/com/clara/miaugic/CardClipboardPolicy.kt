package com.clara.miaugic

import java.util.zip.CRC32

internal object CardClipboardPolicy {
    const val MAX_BYTES = 8 * 1024 * 1024
    const val MAX_SIDE = 4096
    const val MAX_PIXELS = 8 * 1024 * 1024
    const val TTL_MS = 60 * 60 * 1000L
    const val DIRECTORY = "card-clipboard"
    const val ROOT_NAME = "copied_cards"
    val namePattern = Regex("card-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.png")

    private val signature = byteArrayOf(137.toByte(), 80, 78, 71, 13, 10, 26, 10)
    private val header = byteArrayOf(0, 0, 0, 13, 73, 72, 68, 82)
    private val end = byteArrayOf(0, 0, 0, 0, 73, 69, 78, 68, -82, 66, 96, -126)

    fun dimensions(bytes: ByteArray): Pair<Int, Int>? {
        if (bytes.size !in 45..MAX_BYTES ||
            !bytes.copyOfRange(0, 8).contentEquals(signature) ||
            !bytes.copyOfRange(8, 16).contentEquals(header) ||
            !bytes.copyOfRange(bytes.size - 12, bytes.size).contentEquals(end)
        ) return null
        fun uintAt(offset: Int): Long {
            var value = 0L
            for (index in offset until offset + 4) {
                value = (value shl 8) or (bytes[index].toLong() and 255L)
            }
            return value
        }
        val width = uintAt(16)
        val height = uintAt(20)
        if (width !in 1L..MAX_SIDE.toLong() ||
            height !in 1L..MAX_SIDE.toLong() ||
            width * height > MAX_PIXELS
        ) return null
        var offset = 8
        var chunks = 0
        var hasData = false
        while (offset <= bytes.size - 12 && ++chunks <= 2048) {
            val length = uintAt(offset)
            if (length > (bytes.size - offset - 12).toLong()) return null
            val count = length.toInt()
            val type = String(bytes, offset + 4, 4, Charsets.US_ASCII)
            val crc = CRC32().apply { update(bytes, offset + 4, count + 4) }
            if (crc.value != uintAt(offset + 8 + count)) return null
            if (chunks > 1 && type == "IHDR") return null
            if (type == "IDAT" && count > 0) hasData = true
            offset += count + 12
            if (type == "IEND") {
                return if (count == 0 && hasData && offset == bytes.size) {
                    width.toInt() to height.toInt()
                } else null
            }
        }
        return null
    }

    fun fresh(lastModified: Long, now: Long): Boolean =
        lastModified > 0 && now >= lastModified && now - lastModified <= TTL_MS
}
