package com.longu.ll

/**
 * Pure data adapter for the known Codex spriteVersionNumber=2 sheet layout.
 * Independently implemented from the format observed at:
 * https://github.com/YunYueSama/codex-deepseek-pet/blob/15aa825e16c832a049800797789506e639ddba09/packages/codex-exporter/build.cjs
 * No source assets, executable behavior, or manifest-provided crop expressions are loaded here.
 */
internal object PetPackCodex {
    const val FRAME_DURATION_MS = 100
    const val SHEET_WIDTH = 1536
    const val CELL_WIDTH = 192
    const val CELL_HEIGHT = 208
    const val CONTENT_TOP = 16
    const val CONTENT_SIZE = 192

    data class Metadata(val spriteVersionNumber: Int, val spritesheetPath: String,
                        val id: String?, val displayName: String?, val description: String?)
    data class SourceRect(val x: Int, val y: Int, val width: Int, val height: Int)

    /**
     * [right] is stored without mirroring. [left] is already left-facing in the source sheet;
     * the Android importer must pre-mirror that crop because the overlay flips left frames.
     * A null [left] uses the player's ordinary mirrored-right fallback.
     */
    data class Frame(val right: SourceRect, val left: SourceRect? = null,
                     val durationMs: Int = FRAME_DURATION_MS)
    data class Result(val animations: Map<String, List<Frame>>, val warnings: List<String>)

    private val manifestKeys = setOf("id", "displayName", "description", "spriteVersionNumber", "spritesheetPath")
    private val sheetFilename = Regex("[A-Za-z0-9][A-Za-z0-9_-]{0,119}\\.(png|webp)", RegexOption.IGNORE_CASE)

    /** Call only after a bounded standard-JSON parser has converted the root object to values. */
    fun validateManifest(values: Map<String, Any?>): Metadata {
        require(values.keys.all { it in manifestKeys }) { "Unsupported Codex manifest field" }
        val version = values["spriteVersionNumber"] as? Number
            ?: throw IllegalArgumentException("Codex spriteVersionNumber must be numeric")
        val path = values["spritesheetPath"] as? String
            ?: throw IllegalArgumentException("Codex spritesheetPath must be a filename")
        validateLayout(version, path)
        fun text(key: String, maxLength: Int): String? {
            if (!values.containsKey(key)) return null
            val value = values[key] as? String ?: throw IllegalArgumentException("Codex $key must be a string")
            require(value.isNotBlank() && value.length <= maxLength && value.none { it.code < 32 || it.code == 127 }) {
                "Invalid Codex $key"
            }
            return value
        }
        return Metadata(2, path, text("id", 120), text("displayName", 80), text("description", 500))
    }

    /** Structural values only: Android JSON classes and arbitrary behavior fields stay outside. */
    fun validateLayout(version: Number, path: String) {
        require(version.toDouble() == 2.0) { "Unsupported Codex spriteVersionNumber" }
        require(sheetFilename.matches(path)) { "Codex spritesheetPath must be a safe PNG/WebP filename" }
    }

    /** Accept only the verified 8-column, 9-row web or 11-row padded layout. */
    fun plan(sheetWidth: Int, sheetHeight: Int): Result {
        require(sheetWidth == SHEET_WIDTH && sheetHeight in setOf(1872, 2288)) {
            "Unsupported Codex sheet dimensions: expected 1536x1872 or 1536x2288"
        }
        fun crop(row: Int, column: Int): SourceRect {
            val rect = SourceRect(column * CELL_WIDTH, row * CELL_HEIGHT + CONTENT_TOP, CONTENT_SIZE, CONTENT_SIZE)
            require(column in 0..7 && row in 0..8 && rect.x >= 0 && rect.y >= 0 &&
                rect.x + rect.width <= sheetWidth && rect.y + rect.height <= sheetHeight) {
                "Codex frame lies outside the sheet"
            }
            return rect
        }
        fun row(row: Int, count: Int, leftRow: Int? = null): List<Frame> {
            require(count in 1..8)
            return List(count) { column -> Frame(crop(row, column), leftRow?.let { crop(it, column) }) }
        }
        return Result(linkedMapOf(
            "idle" to row(0, 6),
            "walk" to row(1, 8, leftRow = 2),
            "jump" to row(4, 5),
            "pet" to row(3, 4),
            "play" to row(8, 6)
        ), listOf(
            "Codex v2 静态图集兼容：固定每帧 100ms 为兼容策略，不复现原节拍或高级行为",
            "仅映射 idle、walk、jump、pet（wave）、play（understood）；其他动作回退 idle",
            "walk 使用独立左右行；左向裁切需预镜像后交给龙骨的左向翻转显示"
        ))
    }
}
