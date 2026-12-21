package com.longu.ll

import java.io.File
import java.io.InputStream
import java.io.InterruptedIOException
import java.util.Locale
import java.util.zip.ZipFile

/** Bounded, data-only ZIP scanner. No archive entry is ever extracted under its supplied name. */
internal object PetPackArchive {
    data class Contents(val manifest: ByteArray, val images: Map<String, ByteArray>)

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
        var manifest: ByteArray? = null
        val images = linkedMapOf<String, ByteArray>()
        val seen = hashSetOf<String>()
        var total = 0L
        var entries = 0
        ZipFile(file).use { zip ->
            val iterator = zip.entries()
            while (iterator.hasMoreElements()) {
                checkInterrupted()
                val entry = iterator.nextElement()
                require(++entries <= PetPackRules.MAX_ENTRIES) { "ZIP contains more than 96 entries" }
                val path = PetPackRules.validatePath(entry.name, entry.isDirectory)
                require(seen.add(path.lowercase(Locale.ROOT))) { "Duplicate ZIP path (case insensitive)" }
                require(entry.method == 0 || entry.method == 8) { "Unsupported ZIP compression" }
                if (entry.isDirectory) {
                    require(entry.size <= 0) { "Directory entry contains data" }
                    continue
                }
                val isManifest = path == "pet.json"
                require(isManifest || PetPackRules.imagePath(path)) { "Unsupported ZIP resource: $path" }
                if (!isManifest) require(images.size < PetPackRules.MAX_IMAGES) { "ZIP contains more than 64 images" }
                val limit = if (isManifest) PetPackRules.MAX_MANIFEST_BYTES else PetPackRules.MAX_FILE_BYTES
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
                if (isManifest) manifest = data else images[path] = data
            }
        }
        return Contents(manifest ?: throw IllegalArgumentException("ZIP root must contain pet.json"), images)
    }

    private fun checkInterrupted() {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Pet pack import cancelled")
    }
}
