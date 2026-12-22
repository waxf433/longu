package com.longu.ll

import java.io.InputStream

/**
 * Minimal streaming tar reader for Linux rootfs archives (Ubuntu Base).
 *
 * This file is pure JVM (no Android imports) so path safety and parsing can be
 * unit tested. It never writes files itself: the sink decides how to create
 * entries. Unsafe paths, symlink traversal, oversized archives and unknown
 * entry types are rejected; device nodes and FIFOs in the archive are skipped
 * because the chroot launcher provides only the minimal device nodes it needs.
 */
object RootfsTar {
    const val MAX_ENTRIES = 20_000
    const val MAX_TOTAL_BYTES = 512L * 1024 * 1024
    const val MAX_FILE_BYTES = 256L * 1024 * 1024
    const val MAX_PATH_LENGTH = 4096
    const val MAX_LINK_LENGTH = 4096
    private const val MAX_PAX_BYTES = 64 * 1024

    interface Sink {
        fun directory(path: String, mode: Int)
        fun file(path: String, mode: Int, size: Long, data: InputStream)
        fun symlink(path: String, targetPath: String)
        fun hardlink(path: String, targetPath: String)
    }

    class InvalidArchive(message: String) : Exception(message)

    fun extract(input: InputStream, sink: Sink) {
        val header = ByteArray(512)
        var entryCount = 0
        var totalBytes = 0L
        var longName: String? = null
        var longLink: String? = null
        var pax = HashMap<String, String>()
        val globalPax = HashMap<String, String>()
        val symlinks = HashSet<String>()
        val regularFiles = HashSet<String>()

        while (true) {
            if (!readFully(input, header, 0, 512)) break
            if (header.all { it == 0.toByte() }) break
            verifyChecksum(header)
            val type = header[156].toInt().and(0xFF).toChar()
            var name = readString(header, 0, 100)
            val prefix = readString(header, 345, 155)
            if (prefix.isNotEmpty()) name = "$prefix/$name"
            val mode = readNumber(header, 100, 8).toInt()
            var size = readNumber(header, 124, 12)
            var link = readString(header, 157, 100)

            if (type == 'L' || type == 'K') {
                if (size < 0 || size > MAX_PATH_LENGTH.toLong()) {
                    throw InvalidArchive("Long name too large")
                }
                val value = readExactString(input, size.toInt()).trimEnd('\u0000')
                skipPadding(input, size)
                if (type == 'L') longName = value else longLink = value
                continue
            }
            if (type == 'x' || type == 'g') {
                if (size < 0 || size > MAX_PAX_BYTES.toLong()) {
                    throw InvalidArchive("PAX header too large")
                }
                val value = readExactString(input, size.toInt())
                skipPadding(input, size)
                parsePax(value, if (type == 'g') globalPax else pax)
                continue
            }

            val attributes = HashMap<String, String>(globalPax)
            attributes.putAll(pax)
            pax.clear()
            longName?.let { name = it; longName = null }
            longLink?.let { link = it; longLink = null }
            attributes["path"]?.let { name = it }
            attributes["linkpath"]?.let { link = it }
            attributes["size"]?.let {
                size = it.toLongOrNull() ?: throw InvalidArchive("Invalid PAX size")
            }
            if (size < 0 || size > MAX_FILE_BYTES) throw InvalidArchive("Entry too large")
            if (name.length > MAX_PATH_LENGTH || name.indexOf('\u0000') >= 0) {
                throw InvalidArchive("Invalid path")
            }
            if (link.length > MAX_LINK_LENGTH || link.indexOf('\u0000') >= 0) {
                throw InvalidArchive("Invalid link")
            }

            val path = normalizePath(name)
            if (path.isEmpty()) {
                skipData(input, size)
                continue
            }
            if (isInsideSymlink(path, symlinks)) {
                throw InvalidArchive("Path traverses a symlink: $path")
            }
            if (symlinks.contains(path)) {
                throw InvalidArchive("Path already exists as a symlink: $path")
            }
            when (type) {
                '5' -> {
                    sink.directory(path, mode)
                    skipData(input, size)
                }
                '0', '\u0000', '7' -> {
                    entryCount++
                    totalBytes += size
                    if (entryCount > MAX_ENTRIES || totalBytes > MAX_TOTAL_BYTES) {
                        throw InvalidArchive("Archive too large")
                    }
                    regularFiles.add(path)
                    val bounded = BoundedInputStream(input, size)
                    sink.file(path, mode, size, bounded)
                    bounded.drain()
                    skipPadding(input, size)
                }
                '2' -> {
                    if (link.isEmpty()) throw InvalidArchive("Symlink without target")
                    symlinks.add(path)
                    sink.symlink(path, link)
                    skipData(input, size)
                }
                '1' -> {
                    val target = normalizePath(link)
                    if (target.isEmpty() ||
                        isInsideSymlink(target, symlinks) ||
                        symlinks.contains(target) ||
                        !regularFiles.contains(target)
                    ) {
                        throw InvalidArchive("Invalid hardlink target: $link")
                    }
                    sink.hardlink(path, target)
                    skipData(input, size)
                }
                '3', '4', '6' -> {
                    // Device nodes and FIFOs are never created from the archive.
                    skipData(input, size)
                }
                else -> throw InvalidArchive("Unsupported tar entry type: $type")
            }
        }
    }

    fun normalizePath(raw: String): String {
        if (raw.isEmpty() || raw.length > MAX_PATH_LENGTH) throw InvalidArchive("Invalid path length")
        if (raw.indexOf('\u0000') >= 0) throw InvalidArchive("NUL in path")
        if (raw.startsWith("/")) throw InvalidArchive("Absolute path is not allowed")
        val parts = ArrayList<String>()
        for (part in raw.split('/')) {
            when (part) {
                "", "." -> {}
                ".." -> throw InvalidArchive("Parent path segment is not allowed")
                else -> parts.add(part)
            }
        }
        return parts.joinToString("/")
    }

    private fun isInsideSymlink(path: String, symlinks: Set<String>): Boolean {
        if (symlinks.isEmpty()) return false
        var index = path.indexOf('/')
        while (index >= 0) {
            if (symlinks.contains(path.substring(0, index))) return true
            index = path.indexOf('/', index + 1)
        }
        return false
    }

    private fun verifyChecksum(header: ByteArray) {
        val stored = readNumber(header, 148, 8)
        var unsigned = 0L
        var signed = 0L
        for (index in header.indices) {
            val value = if (index in 148..155) 0x20 else header[index].toInt().and(0xFF)
            unsigned += value
            signed += if (index in 148..155) 0x20 else header[index].toInt()
        }
        if (stored != unsigned && stored != signed) throw InvalidArchive("Bad tar checksum")
    }

    private fun readNumber(header: ByteArray, offset: Int, length: Int): Long {
        if (header[offset].toInt() and 0x80 != 0) {
            var value = 0L
            for (index in 1 until length) {
                value = (value shl 8) or (header[offset + index].toLong() and 0xFF)
            }
            return value
        }
        val text = readString(header, offset, length).trim { it == ' ' || it == '\u0000' }
        if (text.isEmpty()) return 0
        return try {
            text.toLong(8)
        } catch (_: NumberFormatException) {
            throw InvalidArchive("Invalid numeric field")
        }
    }

    private fun readString(header: ByteArray, offset: Int, length: Int): String {
        var end = offset
        val limit = offset + length
        while (end < limit && header[end] != 0.toByte()) end++
        return String(header, offset, end - offset, Charsets.UTF_8)
    }

    private fun readExactString(input: InputStream, size: Int): String {
        val buffer = ByteArray(size)
        if (size > 0 && !readFully(input, buffer, 0, size)) throw InvalidArchive("Truncated metadata")
        return String(buffer, Charsets.UTF_8)
    }

    private fun parsePax(text: String, target: MutableMap<String, String>) {
        var position = 0
        while (position < text.length) {
            val space = text.indexOf(' ', position)
            if (space <= position) throw InvalidArchive("Bad PAX header")
            val length = text.substring(position, space).toIntOrNull()
                ?: throw InvalidArchive("Bad PAX length")
            if (length <= 0 || position + length > text.length) throw InvalidArchive("Bad PAX length")
            val record = text.substring(position, position + length)
            val body = record.substring(space - position + 1).trimEnd('\n')
            val equals = body.indexOf('=')
            if (equals > 0) target[body.substring(0, equals)] = body.substring(equals + 1)
            position += length
        }
    }

    private fun readFully(input: InputStream, buffer: ByteArray, offset: Int, length: Int): Boolean {
        var read = 0
        while (read < length) {
            val count = input.read(buffer, offset + read, length - read)
            if (count < 0) {
                if (read == 0) return false
                throw InvalidArchive("Truncated archive")
            }
            read += count
        }
        return true
    }

    private fun skipData(input: InputStream, size: Long) {
        var remaining = size
        val buffer = ByteArray(4096)
        while (remaining > 0) {
            val count = input.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
            if (count < 0) throw InvalidArchive("Truncated archive")
            remaining -= count
        }
        skipPadding(input, size)
    }

    private fun skipPadding(input: InputStream, size: Long) {
        val padding = ((512 - (size % 512)) % 512).toInt()
        if (padding == 0) return
        val buffer = ByteArray(padding)
        if (!readFully(input, buffer, 0, padding)) throw InvalidArchive("Truncated archive padding")
    }

    private class BoundedInputStream(
        private val input: InputStream,
        private var remaining: Long,
    ) : InputStream() {
        override fun read(): Int {
            if (remaining <= 0) return -1
            val value = input.read()
            if (value >= 0) remaining--
            return value
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (remaining <= 0) return -1
            val count = input.read(buffer, offset, minOf(length.toLong(), remaining).toInt())
            if (count > 0) remaining -= count
            return count
        }

        fun drain() {
            val buffer = ByteArray(4096)
            while (remaining > 0) {
                val count = read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                if (count < 0) throw InvalidArchive("Truncated file data")
            }
        }
    }
}
