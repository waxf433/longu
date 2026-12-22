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
                        val behaviors: ByteArray? = null)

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
            val json = "pet.json" in files
            require(!(json && xmlPaths.isNotEmpty()) && xmlPaths.size <= 1) { "Ambiguous pet pack manifests" }
            val xmlPath = xmlPaths.singleOrNull()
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

    private fun checkInterrupted() {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Pet pack import cancelled")
    }
}
