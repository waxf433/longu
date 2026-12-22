package com.longu.ll

import java.util.Locale

/** Data-only adapter for dafeiyu-pet's three-view sprite layout; never loads its Python runtime. */
internal object PetPackDafeiyu {
    private val sprite = Regex("sprites/(正面|侧面|背面)(?:_([1-9][0-9]*))?\\.png", RegexOption.IGNORE_CASE)
    private val notes = setOf("readme", "readme.txt", "readme.md", "license", "license.txt", "license.md")
    private val views = setOf("正面", "侧面", "背面")

    data class Layout(val root: String, val front: String, val side: String, val back: String) {
        val selectedPaths: Set<String> get() = setOf(front, side, back)
        fun isImage(path: String): Boolean = path.startsWith(root) &&
            (sprite.matches(path.removePrefix(root)) || path.removePrefix(root).equals("sprites/icon.png", ignoreCase = true))
    }

    /** One optional wrapper directory, complete size sets, and no executable/repository resources. */
    fun detect(files: List<String>): Layout {
        require(files.isNotEmpty() && files.size <= PetPackRules.MAX_ENTRIES) { "Invalid three-view pack entry count" }
        val seen = hashSetOf<String>()
        val roots = linkedSetOf<String>()
        for (path in files) {
            PetPackRules.validatePath(path)
            require(seen.add(path.lowercase(Locale.ROOT))) { "Duplicate ZIP path (case insensitive)" }
            val parts = path.split('/')
            when {
                parts.size == 2 && sprite.matches(path) -> roots.add("")
                parts.size == 3 && sprite.matches(parts.drop(1).joinToString("/")) -> roots.add(parts.first() + "/")
            }
        }
        require(roots.size == 1) { "Expected one unambiguous sprites three-view directory" }
        val root = roots.single()
        val variants = linkedMapOf<String, MutableMap<String, String>>()
        for (path in files) {
            require(path.startsWith(root)) { "Resource outside three-view root: $path" }
            val relative = path.removePrefix(root)
            val match = sprite.matchEntire(relative)
            when {
                match != null -> {
                    val view = match.groupValues[1]
                    val size = match.groupValues[2]
                    require(variants.getOrPut(size) { linkedMapOf() }.put(view, path) == null) { "Ambiguous three-view sprite" }
                }
                relative.equals("sprites/icon.png", ignoreCase = true) -> Unit
                relative.lowercase(Locale.ROOT) in notes -> Unit
                else -> throw IllegalArgumentException("Unsupported three-view resource: $path")
            }
        }
        require(variants.isNotEmpty() && variants.values.all { it.keys == views }) { "Every sprite size requires 正面, 侧面 and 背面" }
        // Original-resolution assets take precedence; otherwise select the largest complete suffix.
        val chosen = variants[""] ?: variants.getValue(variants.keys.maxWith(compareBy<String> { it.length }.thenBy { it }))
        return Layout(root, chosen.getValue("正面"), chosen.getValue("侧面"), chosen.getValue("背面"))
    }

    fun convert(layout: Layout, source: Map<String, ByteArray>): PetPackArchive.Contents {
        require(source.keys == layout.selectedPaths) { "Missing selected three-view image" }
        val images = linkedMapOf(
            "sprites/front.png" to source.getValue(layout.front),
            "sprites/side.png" to source.getValue(layout.side),
            "sprites/back.png" to source.getValue(layout.back))
        // Fixed JSON deliberately contains no archive-controlled names or strings.
        val manifest = """{"formatVersion":1,"name":"大肥鱼三视图","animations":{"idle":[{"file":"sprites/front.png","durationMs":200}],"walk":[{"file":"sprites/side.png","durationMs":200}],"climb":[{"file":"sprites/back.png","durationMs":200}],"fall":[{"file":"sprites/front.png","durationMs":200}],"drag":[{"file":"sprites/front.png","durationMs":200}],"jump":[{"file":"sprites/front.png","durationMs":200}]}}""".toByteArray(Charsets.UTF_8)
        // Upstream _set_dir uses facing=1 for left and -1 for right; paintEvent mirrors -1.
        // Therefore its unmodified side sprite faces left, opposite the pet.json baseline.
        return PetPackArchive.Contents(manifest, images, sourceName = "大肥鱼三视图",
            warnings = listOf("三视图素材包，原生模拟运动，不运行Python", "侧面原图按上游左向约定转换为右向基线；未导入呼吸、摇摆或渐变程序"),
            mirrorPaths = setOf("sprites/side.png"))
    }
}
