package com.longu.ll

import java.io.File

/** Filesystem and admission rules shared by the native store and plain JVM tests. */
object PetPackLibrary {
    class CapacityException(message: String) : IllegalArgumentException(message)
    const val MAX_PACKS = 12
    const val MAX_PACK_BYTES = 24L * 1024 * 1024
    const val MAX_LIBRARY_BYTES = 128L * 1024 * 1024
    const val MAX_INDEX_BYTES = 4096L
    const val MAX_SCAN_DIRECTORIES = 64
    const val MAX_PACK_FILES = 257 // validated.json + at most 256 directional images
    private val tokenPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    private val framePattern = Regex("frame_[0-9]{1,3}\\.png")

    fun validToken(token: String): Boolean = tokenPattern.matches(token)

    fun directory(root: File, token: String): File {
        require(validToken(token)) { "Invalid pack token" }
        val parent = root.canonicalFile
        return File(parent, token).also {
            require(it.canonicalFile == it.absoluteFile && it.canonicalFile.parentFile == parent) { "Invalid pack target" }
        }
    }

    /** No recursion, links, unknown files, or unbounded directory enumeration. */
    fun bytes(directory: File): Long {
        require(directory.isDirectory && directory.absoluteFile == directory.canonicalFile) { "Invalid pack directory" }
        var total = 0L
        var count = 0
        val files = directory.listFiles() ?: throw IllegalStateException("Could not read saved pack files")
        require(files.size <= MAX_PACK_FILES) { "Too many saved pack files" }
        for (file in files) {
            require(file.name == "validated.json" || framePattern.matches(file.name)) { "Unexpected saved pack file" }
            require(file.isFile && file.absoluteFile == file.canonicalFile && file.canonicalFile.parentFile == directory.canonicalFile) {
                "Unsafe saved pack file"
            }
            val length = file.length()
            require(length > 0 && length <= MAX_PACK_BYTES - total) { "Saved pack exceeds 24 MiB" }
            total += length
            count++
        }
        require(count > 0) { "Empty saved pack" }
        return total
    }

    fun admit(existing: Map<String, Long>, token: String, bytes: Long) {
        require(validToken(token)) { "Invalid pack token" }
        require(bytes in 1..MAX_PACK_BYTES) { "角色包不能超过 24 MiB" }
        require(existing.keys.all(::validToken) && existing.values.all { it in 1..MAX_PACK_BYTES }) { "Invalid saved library" }
        val next = existing + (token to bytes)
        if (next.size > MAX_PACKS) throw CapacityException("角色库最多保存 12 个角色包，请先删除不需要的角色")
        if (next.values.sum() > MAX_LIBRARY_BYTES) throw CapacityException("角色库累计不能超过 128 MiB，请先删除不需要的角色")
    }

    fun selected(tokens: Set<String>, token: String): String {
        require(validToken(token) && token in tokens) { "角色不在已验证的角色库中" }
        return token
    }

    fun removable(tokens: Set<String>, token: String, active: String?): String {
        selected(tokens, token)
        require(token != active) { "请先停用当前角色，再从角色库删除" }
        return token
    }

    fun candidates(root: File): List<String> {
        val files = root.listFiles() ?: throw IllegalStateException("Could not read pet library")
        require(files.size <= MAX_SCAN_DIRECTORIES + 8) { "Too many private pet library entries" }
        val candidates = files.filter { validToken(it.name) }
        require(candidates.size <= MAX_SCAN_DIRECTORIES) { "Too many private pet directories" }
        return candidates.map { it.name }.sorted()
    }

    /** Restore a deletion interrupted before the index committed its removal. */
    fun recoverDeletions(root: File, indexed: Set<String>) {
        require(indexed.size <= MAX_SCAN_DIRECTORIES && indexed.all(::validToken))
        val parent = root.canonicalFile
        for (token in indexed) {
            val target = directory(parent, token)
            val tombstone = File(parent, "deleted_$token")
            if (!target.exists() && tombstone.exists()) {
                bytes(tombstone) // flat private files, no links or supplied paths
                check(tombstone.renameTo(target)) { "Could not recover interrupted pet deletion" }
            }
        }
    }
}
