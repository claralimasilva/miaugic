package com.clara.miaugic

import org.junit.Assert.assertEquals
import org.junit.Test

class ApkAssetSelectionTest {
    private val tag = "v1.0.7"
    private val universal = "Miaugic-v1.0.7.apk"
    private val arm64 = "Miaugic-arm64-v8a-v1.0.7.apk"
    private val arm = "Miaugic-armeabi-v7a-v1.0.7.apk"
    private val x64 = "Miaugic-x86_64-v1.0.7.apk"

    @Test
    fun prefersArm64WhenAdvertisedFirst() {
        assertEquals(2, selectApkAsset(tag, listOf("arm64-v8a", "armeabi-v7a"), listOf(universal, arm, arm64)))
    }

    @Test
    fun otherwiseFollowsDevicePreference() {
        assertEquals(1, selectApkAsset(tag, listOf("x86_64", "armeabi-v7a"), listOf(arm, x64, universal)))
    }

    @Test
    fun usesUniversalWhenNoCompatibleVariantIsListed() {
        assertEquals(2, selectApkAsset(tag, listOf("x86", "armeabi"), listOf(arm64, x64, universal)))
    }

    @Test
    fun ignoresSimilarFilenamesAndOldTags() {
        assertEquals(
            3,
            selectApkAsset(
                tag,
                listOf("arm64-v8a"),
                listOf("miaugic-arm64-v8a-v1.0.7.apk", "Miaugic-arm64-v8a-v1.0.6.apk", "$arm64.zip", universal),
            ),
        )
    }

    @Test(expected = IllegalStateException::class)
    fun duplicateCompatibleVariantDoesNotFallBack() {
        selectApkAsset(tag, listOf("arm64-v8a"), listOf(arm64, universal, arm64))
    }

    @Test(expected = IllegalStateException::class)
    fun refusesReleaseWithOnlyIncompatibleVariant() {
        selectApkAsset(tag, listOf("x86_64"), listOf(arm64))
    }
}
