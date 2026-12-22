package com.longu.ll

import java.io.File
import java.io.InputStream
import java.io.InterruptedIOException
import java.util.Locale
import java.util.zip.ZipFile

/** Bounded, data-only ZIP scanner. No archive entry is ever extracted under its supplied name. */
internal object PetPackArchive {
    data class Contents(val manifest: ByteArray, val images: Map<String, ByteArray>,
                        val format: String = "dragonbone", val sourceName: String = "Shimeji",
                        val behaviors: ByteArray? = null, val warnings: List<String> = emptyList(),
                        val mirrorPaths: Set<String> = emptySet(),
                        val leftPaths: Map<String, String> = emptyMap())

    fun copyZip(input: InputStream, target: File) {
        target.outputStream().use { output ->
            val buffer = ByteArray(8192)
            var total = 0L
            while (true) {
                checkInterrupted()
                val count = input.read(buffer)
                if (count < 0) break
                total += count
                require(total <= PetPackRules.MAX_ZIP_BYTES) { "ZIP exceeds 20 MB" }
                output.write(buffer, 0, count)
            }
        }
    }

    fun scan(file: File): Contents {
        require(file.length() <= PetPackRules.MAX_ZIP_BYTES) { "ZIP exceeds 20 MB" }
        val images = linkedMapOf<String, ByteArray>()
        val seen = hashSetOf<String>()
        var total = 0L
        var entries = 0
        ZipFile(file).use { zip ->
            // Choose one unambiguous layout before reading any payload. JSON retains its original limits.
            require(zip.size() <= PetPackRules.MAX_SHIMEJI_ENTRIES) { "ZIP contains too many entries" }
            val files = zip.entries().asSequence().filter { !it.isDirectory }.map { it.name }.toList()
            val xmlPaths = files.filter { it == "conf/actions.xml" ||
                (it.count { char -> char == '/' } == 2 && it.endsWith("/conf/actions.xml")) }
            val petPaths = files.filter { it == "pet.json" ||
                (it.count { char -> char == '/' } == 1 && it.endsWith("/pet.json")) }
            if (petPaths.size == 1 && xmlPaths.isEmpty()) {
                // Read only a bounded manifest to identify the distinct Codex v2 schema.
                val entry = zip.getEntry(petPaths.single())
                require(entry.size <= PetPackRules.MAX_MANIFEST_BYTES)
                val header = zip.getInputStream(entry).use { input ->
                    val output = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (output.size() <= PetPackRules.MAX_MANIFEST_BYTES) {
                        checkInterrupted()
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
                require(header.size <= PetPackRules.MAX_MANIFEST_BYTES)
                if (Regex("\"spriteVersionNumber\"\\s*:").containsMatchIn(String(header, Charsets.UTF_8))) {
                    return scanCodex(zip, petPaths.single())
                }
            }
            val json = "pet.json" in files
            require(!(json && xmlPaths.isNotEmpty()) && xmlPaths.size <= 1) { "Ambiguous pet pack manifests" }
            val xmlPath = xmlPaths.singleOrNull()
            if (!json && xmlPath == null) {
                // A malformed/unsupported existing manifest must never downgrade to another format.
                require(files.none { it.substringAfterLast('/').lowercase(Locale.ROOT) in setOf("pet.json", "actions.xml") }) {
                    "Unsupported pet pack manifest location"
                }
                return scanDafeiyu(zip, files)
            }
            require(json || xmlPath != null) { "ZIP requires pet.json or conf/actions.xml (optionally inside one root directory)" }
            val root = xmlPath?.removeSuffix("conf/actions.xml").orEmpty()
            val maxEntries = if (json) PetPackRules.MAX_ENTRIES else PetPackRules.MAX_SHIMEJI_ENTRIES
            val maxImages = if (json) PetPackRules.MAX_IMAGES else PetPackRules.MAX_SHIMEJI_IMAGES
            var manifest: ByteArray? = null
            var behaviors: ByteArray? = null
            val iterator = zip.entries()
            while (iterator.hasMoreElements()) {
                checkInterrupted()
                val entry = iterator.nextElement()
                require(++entries <= maxEntries) { "ZIP contains too many entries (limit $maxEntries)" }
                val path = PetPackRules.validatePath(entry.name, entry.isDirectory)
                require(seen.add(path.lowercase(Locale.ROOT))) { "Duplicate ZIP path (case insensitive)" }
                require(entry.method == 0 || entry.method == 8) { "Unsupported ZIP compression" }
                if (entry.isDirectory) {
                    require(entry.size <= 0) { "Directory entry contains data" }
                    continue
                }
                require(json || path.startsWith(root)) { "Resource outside Shimeji root: $path" }
                val relative = path.removePrefix(root)
                val isManifest = if (json) path == "pet.json" else path == xmlPath
                val isBehaviors = !json && relative == "conf/behaviors.xml"
                val isImage = PetPackRules.imagePath(relative) && (json || relative.startsWith("img/"))
                val isNote = !json && relative.lowercase(Locale.ROOT) in setOf("readme.txt", "readme.md", "license", "license.txt")
                require(isManifest || isBehaviors || isImage || isNote) { "Unsupported ZIP resource: $path" }
                if (isImage) require(images.size < maxImages) { "ZIP contains too many images (limit $maxImages)" }
                val limit = if (isImage) PetPackRules.MAX_FILE_BYTES else PetPackRules.MAX_MANIFEST_BYTES
                require(entry.size < 0 || entry.size <= limit) { "ZIP resource is too large: $path" }
                val data = zip.getInputStream(entry).use { input ->
                    val output = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    var size = 0
                    while (true) {
                        checkInterrupted()
                        val count = input.read(buffer)
                        if (count < 0) break
                        size += count
                        total += count
                        require(size <= limit && total <= PetPackRules.MAX_TOTAL_BYTES) { "ZIP unpacked size limit exceeded" }
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
                when {
                    isManifest -> manifest = data
                    isBehaviors -> behaviors = data
                    isImage -> images[relative] = data
                }
            }
            return Contents(requireNotNull(manifest), images, if (json) "dragonbone" else "shimeji",
                root.removeSuffix("/").ifBlank { "Shimeji" }.take(80), behaviors)
        }
    }

    private fun scanDafeiyu(zip: ZipFile, files: List<String>): Contents {
        require(zip.size() <= PetPackRules.MAX_ENTRIES) { "ZIP contains too many entries" }
        val layout = PetPackDafeiyu.detect(files)
        val seen = hashSetOf<String>()
        val images = linkedMapOf<String, ByteArray>()
        var total = 0L
        var imageCount = 0
        val iterator = zip.entries()
        while (iterator.hasMoreElements()) {
            checkInterrupted()
            val entry = iterator.nextElement()
            val path = PetPackRules.validatePath(entry.name, entry.isDirectory)
            require(seen.add(path.lowercase(Locale.ROOT))) { "Duplicate ZIP path (case insensitive)" }
            require(entry.method == 0 || entry.method == 8) { "Unsupported ZIP compression" }
            if (entry.isDirectory) {
                require(entry.size <= 0) { "Directory entry contains data" }
                require(path == layout.root.removeSuffix("/") || path == layout.root + "sprites") {
                    "Unsupported three-view directory: $path"
                }
                continue
            }
            val image = layout.isImage(path)
            if (image) require(++imageCount <= PetPackRules.MAX_IMAGES) { "ZIP contains too many images" }
            val limit = if (image) PetPackRules.MAX_FILE_BYTES else PetPackRules.MAX_MANIFEST_BYTES
            require(entry.size < 0 || entry.size <= limit) { "ZIP resource is too large: $path" }
            val data = zip.getInputStream(entry).use { input ->
                val output = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                var size = 0
                while (true) {
                    checkInterrupted()
                    val count = input.read(buffer)
                    if (count < 0) break
                    size += count
                    total += count
                    require(size <= limit && total <= PetPackRules.MAX_TOTAL_BYTES) { "ZIP unpacked size limit exceeded" }
                    // Notes and unselected size variants are validated but never retained.
                    if (path in layout.selectedPaths) output.write(buffer, 0, count)
                }
                output.toByteArray()
            }
            if (path in layout.selectedPaths) images[path] = data
        }
        return PetPackDafeiyu.convert(layout, images)
    }

    private fun scanCodex(zip: ZipFile, manifestPath: String): Contents {
        require(zip.size() <= PetPackRules.MAX_ENTRIES) { "ZIP contains too many entries" }
        val root = manifestPath.removeSuffix("pet.json")
        val seen = hashSetOf<String>()
        val images = linkedMapOf<String, ByteArray>()
        var manifest: ByteArray? = null
        var total = 0L
        val iterator = zip.entries()
        while (iterator.hasMoreElements()) {
            checkInterrupted()
            val entry = iterator.nextElement()
            val path = PetPackRules.validatePath(entry.name, entry.isDirectory)
            require(seen.add(path.lowercase(Locale.ROOT))) { "Duplicate ZIP path" }
            require(entry.method == 0 || entry.method == 8) { "Unsupported ZIP compression" }
            if (entry.isDirectory) {
                require(entry.size <= 0 && path == root.removeSuffix("/")) { "Unexpected Codex directory" }
                continue
            }
            require(path.startsWith(root)) { "Resource outside Codex root" }
            val relative = path.removePrefix(root)
            val image = relative.matches(Regex("[A-Za-z0-9][A-Za-z0-9_-]{0,119}\\.(png|webp)", RegexOption.IGNORE_CASE))
            require(relative == "pet.json" || image || relative.lowercase(Locale.ROOT) in
                setOf("readme.md", "readme.txt", "license", "license.txt", "license.md", "asset_license.md")) { "Unsupported Codex resource: $relative" }
            if (image) require(images.size < 4) { "Too many Codex sheets" }
            val limit = if (image) PetPackRules.MAX_FILE_BYTES else PetPackRules.MAX_MANIFEST_BYTES
            require(entry.size < 0 || entry.size <= limit)
            val bytes = zip.getInputStream(entry).use { input ->
                val output = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    checkInterrupted()
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    require(output.size() + count <= limit && total <= PetPackRules.MAX_TOTAL_BYTES)
                    output.write(buffer, 0, count)
                }
                output.toByteArray()
            }
            if (relative == "pet.json") manifest = bytes
            else if (image) images[relative] = bytes
        }
        return Contents(requireNotNull(manifest), images, "codex", "Codex v2")
    }

    private fun checkInterrupted() {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Pet pack import cancelled")
    }
}
