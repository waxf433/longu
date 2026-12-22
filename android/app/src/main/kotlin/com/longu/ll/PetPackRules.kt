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
    const val MAX_SHIMEJI_ENTRIES = 512
    const val MAX_SHIMEJI_IMAGES = 256
    const val MAX_SHIMEJI_FRAMES = 256
    const val MAX_VALIDATED_BYTES = 512 * 1024
    val actions = setOf("idle", "walk", "jump", "fall", "fly", "climb", "drag", "pet", "feed", "play")

    fun playbackDuration(value: Number): Int {
        val millis = value.toDouble()
        require(millis.isFinite() && millis in 1.0..60000.0 && millis % 1.0 == 0.0) { "Invalid playback duration" }
        return millis.toInt()
    }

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

    /** Bound parser recursion before handing untrusted JSON to Android's JSONTokener. */
    fun validateManifestStructure(bytes: ByteArray) {
        require(bytes.size <= MAX_MANIFEST_BYTES) { "Manifest is too large" }
        var quoted = false
        var escaped = false
        var depth = 0
        val token = StringBuilder()
        val number = Regex("-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?")
        fun flushToken() {
            if (token.isEmpty()) return
            val value = token.toString()
            require(value in setOf("true", "false", "null") || number.matches(value)) { "Invalid JSON token" }
            token.setLength(0)
        }
        for (byte in bytes) {
            val char = byte.toInt().toChar()
            if (quoted) {
                if (escaped) escaped = false
                else if (char == '\\') escaped = true
                else if (char == '"') quoted = false
            } else {
                if (token.isNotEmpty() && char !in "{}[]:, \t\r\n") {
                    token.append(char)
                    continue
                }
                flushToken()
                when (char) {
                    '\'', '/', '#' -> throw IllegalArgumentException("Manifest must use standard JSON strings without comments")
                    '"' -> quoted = true
                    '{', '[' -> {
                        depth++
                        require(depth <= 16) { "Manifest nesting is too deep" }
                    }
                    '}', ']' -> {
                        depth--
                        require(depth >= 0) { "Unbalanced manifest" }
                    }
                    ':', ',', ' ', '\t', '\r', '\n' -> Unit
                    else -> token.append(char)
                }
            }
        }
        flushToken()
        require(!quoted && depth == 0) { "Incomplete manifest" }
    }
}
