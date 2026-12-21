package com.clara.miaugic

private val publishedAbis = setOf("arm64-v8a", "armeabi-v7a", "x86_64")
private val stableTag = Regex("v(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)")

/**
 * Selects only an exact official filename. Once a matching name is listed,
 * the caller must validate it and fail if invalid, not try a different APK.
 */
internal fun selectApkAsset(tag: String, deviceAbis: List<String>, names: List<String>): Int {
    require(tag.length <= 65 && stableTag.matches(tag))
    val preferred = deviceAbis.filter { it in publishedAbis }.distinct()
    val candidates = preferred.map { "Miaugic-$it-$tag.apk" } + "Miaugic-$tag.apk"
    for (candidate in candidates) {
        val matching = names.indices.filter { names[it] == candidate }
        check(matching.size <= 1) { "Duplicate release asset" }
        if (matching.isNotEmpty()) return matching.single()
    }
    error("No APK for this release")
}
