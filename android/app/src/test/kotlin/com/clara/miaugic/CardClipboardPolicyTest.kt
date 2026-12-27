package com.clara.miaugic

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.util.zip.CRC32
import java.util.zip.DeflaterOutputStream

class CardClipboardPolicyTest {
    private fun syntheticPng(width: Int = 1, height: Int = 1, includeData: Boolean = true): ByteArray {
        val output = ByteArrayOutputStream()
        val data = DataOutputStream(output)
        data.write(byteArrayOf(137.toByte(), 80, 78, 71, 13, 10, 26, 10))
        fun chunk(type: String, bytes: ByteArray) {
            val name = type.toByteArray(Charsets.US_ASCII)
            data.writeInt(bytes.size)
            data.write(name)
            data.write(bytes)
            val crc = CRC32().apply { update(name); update(bytes) }
            data.writeInt(crc.value.toInt())
        }
        val ihdr = ByteArrayOutputStream().also {
            val header = DataOutputStream(it)
            header.writeInt(width)
            header.writeInt(height)
            header.write(byteArrayOf(8, 6, 0, 0, 0))
        }
        chunk("IHDR", ihdr.toByteArray())
        if (includeData) {
            val pixels = ByteArrayOutputStream()
            DeflaterOutputStream(pixels).use { it.write(byteArrayOf(0, -1, 0, 0, -1)) }
            chunk("IDAT", pixels.toByteArray())
        }
        chunk("IEND", byteArrayOf())
        return output.toByteArray()
    }

    @Test
    fun acceptsSyntheticPngAndRejectsTamperedOrIncompleteBytes() {
        val png = syntheticPng()
        assertEquals(1 to 1, CardClipboardPolicy.dimensions(png))
        assertNull(CardClipboardPolicy.dimensions(png.copyOf(png.size - 1)))
        assertNull(CardClipboardPolicy.dimensions(png + byteArrayOf(0)))
        assertNull(CardClipboardPolicy.dimensions(syntheticPng(includeData = false)))
        val tampered = png.copyOf().also { it[41] = (it[41].toInt() xor 1).toByte() }
        assertNull(CardClipboardPolicy.dimensions(tampered))
        assertNull(CardClipboardPolicy.dimensions("https://example.invalid/card.png".toByteArray()))
    }

    @Test
    fun boundsDimensionsSizeAndExpiry() {
        assertNull(CardClipboardPolicy.dimensions(syntheticPng(width = 4097)))
        assertNull(CardClipboardPolicy.dimensions(syntheticPng(width = 4096, height = 4096)))
        assertNull(CardClipboardPolicy.dimensions(ByteArray(CardClipboardPolicy.MAX_BYTES + 1)))
        assertTrue(CardClipboardPolicy.fresh(1000, 1000 + CardClipboardPolicy.TTL_MS))
        assertFalse(CardClipboardPolicy.fresh(1000, 1001 + CardClipboardPolicy.TTL_MS))
        assertFalse(CardClipboardPolicy.fresh(2000, 1000))
        assertTrue(CardClipboardPolicy.namePattern.matches("card-12345678-1234-1234-1234-123456789abc.png"))
        assertFalse(CardClipboardPolicy.namePattern.matches("../private.png"))
        assertFalse(CardClipboardPolicy.namePattern.matches("card-12345678-1234-1234-1234-123456789abc.apk"))
    }
}
