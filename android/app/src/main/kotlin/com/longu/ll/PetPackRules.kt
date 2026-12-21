package com.longu.ll

import java.util.Locale

/** Pure validation shared by ZIP entry names and manifest frame references. */
internal object PetPackRules {
    const val MAX_ZIP_BYTES = 20 * 1024 * 1024
    const val MAX_TOTAL_BYTES = 24 * 1024 * 1024
    const val MAX_FILE_BYTES = 2 * 1024 * 1024
    const val MAX_MANIFEST_BYTES = 128 * 1024
    const val MAX_ENTRIES = 96
    const val MAX_IMAGES = 64
    const val MAX_FRAMES = 32
    val actions = setOf("idle", "walk", "jump", "fall", "fly", "drag", "pet", "feed", "play")

    fun validatePath(path: String, directory: Boolean = false): String {
        require(path.isNotEmpty() && path.length <= 240) { "Invalid ZIP path length" }
        require(!path.startsWith('/') && !path.contains('\\') && !path.contains(':')) { "Unsafe ZIP path" }
        require(path.none { it.code < 32 || it.code == 127 }) { "Unsafe ZIP path" }
        val normalized = if (directory && path.endsWith('/')) path.dropLast(1) else path
        require(normalized.split('/').all { it.isNotEmpty() && it != "." && it != ".." }) { "Unsafe ZIP path" }
        return normalized
    }

    fun imagePath(path: String): Boolean {
        validatePath(path)
        return path.substringAfterLast('.', "").lowercase(Locale.ROOT) in setOf("png", "jpg", "jpeg", "webp")
    }

    fun duration(value: Number): Int {
        val millis = value.toDouble()
        require(millis.isFinite() && millis in 50.0..2000.0 && millis % 1.0 == 0.0) { "Frame durationMs must be an integer from 50 to 2000" }
        return millis.toInt()
    }
}
