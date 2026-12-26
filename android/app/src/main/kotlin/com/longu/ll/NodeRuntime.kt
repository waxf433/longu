package com.longu.ll

import java.io.DataInputStream
import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.net.URL
import java.nio.channels.Channels
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE
import java.nio.file.attribute.BasicFileAttributes
import java.nio.file.attribute.PosixFilePermission.OWNER_EXECUTE
import java.nio.file.attribute.PosixFilePermissions
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream
import javax.net.ssl.HttpsURLConnection

private const val VERSION = "24.24.0"
private const val PREFIX = "node-v$VERSION-linux-arm64"
private const val SOURCE = "https://nodejs.org/dist/v$VERSION/$PREFIX.tar.gz"
private const val REQUIRED_BYTES = 384L * 1024 * 1024
private const val MAX_TAR_BYTES = 256L * 1024 * 1024
private const val MARKER = ".dragonbone-node"
private val ownerRwx = PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rwx------"))
private val ownerRw = PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rw-------"))
private val links = mapOf(
    "bin/npm" to "../lib/node_modules/npm/bin/npm-cli.js",
    "bin/npx" to "../lib/node_modules/npm/bin/npx-cli.js",
    "bin/corepack" to "../lib/node_modules/corepack/dist/corepack.js",
)

/** The bridge gates install on explicit consent, ARM64, an idle, unmounted Ubuntu and exclusive I/O. */
object NodeRuntime {
    // https://nodejs.org/dist/v24.24.0/SHASUMS256.txt. No caller-supplied URLs or checksums.
    private val release = NodeDistribution(
        sizeBytes = 58_151_492L,
        sha256 = "b6f6681e3560e4d61ffbcd6686e25640624276f4b6b28015647bbeee0fb9a5a8",
        nodeBytes = 123_456_600L,
    )

    fun state(filesDir: File): Map<String, Any?> = release.state(filesDir)

    fun install(filesDir: File) {
        val connection = URL(SOURCE).openConnection() as HttpsURLConnection
        try {
            release.install(filesDir) { openOfficial(connection) }
        } finally {
            connection.disconnect()
        }
    }

    internal fun openOfficial(connection: HttpsURLConnection): InputStream {
        check(connection.url.toExternalForm() == SOURCE) { "Node.js 下载地址无效" }
        connection.instanceFollowRedirects = false
        connection.useCaches = false
        connection.connectTimeout = 15_000
        connection.readTimeout = 30_000
        connection.setRequestProperty("Accept-Encoding", "identity")
        check(connection.responseCode == 200) { "Node.js 官方下载失败，不跟随重定向" }
        check(connection.contentLengthLong.let { it == -1L || it == release.sizeBytes }) {
            "Node.js 下载大小与官方发布值不符"
        }
        return connection.inputStream
    }
}

/** Pure JVM installer, also exercised offline with a small independently pinned fixture. */
internal class NodeDistribution(val sizeBytes: Long, private val sha256: String, private val nodeBytes: Long) {
    private val receipt = "$VERSION\n$sha256\n".toByteArray()
    private data class Destination(val local: Path, val hasLocal: Boolean, val parentKey: Any?) {
        val node: Path get() = local.resolve("node")
    }

    // Check every component before looking at any child, including broken symlinks.
    private fun destination(filesDir: File): Destination {
        var path = filesDir.toPath()
        for (part in listOf("", "linux", "rootfs", "home", "dragon")) {
            path = path.resolve(part)
            check(Files.isDirectory(path, NOFOLLOW_LINKS)) { "请先准备 Ubuntu 并检查用户目录，不能使用符号链接" }
        }
        val local = path.resolve(".local")
        val hasLocal = !Files.notExists(local, NOFOLLOW_LINKS)
        check(!hasLocal || Files.isDirectory(local, NOFOLLOW_LINKS)) { "用户 .local 不是普通目录，不会覆盖" }
        val parent = if (hasLocal) local else path
        val key = Files.readAttributes(parent, BasicFileAttributes::class.java, NOFOLLOW_LINKS).fileKey()
        return Destination(local, hasLocal, key)
    }

    fun state(filesDir: File): Map<String, Any?> {
        var installed = false
        val blocked = try {
            val node = destination(filesDir).node
            if (Files.notExists(node, NOFOLLOW_LINKS)) {
                null
            } else if (isComplete(node)) {
                installed = true
                null
            } else {
                "用户目录 .local/node 已存在或不完整，不会覆盖"
            }
        } catch (error: IllegalStateException) {
            error.message
        } catch (_: IOException) {
            "无法核对 Node.js 目录，不会覆盖"
        }
        return mapOf(
            "nodeInstalled" to installed,
            "nodeVersion" to VERSION.takeIf { installed },
            "nodeRelease" to VERSION,
            "nodeUrl" to SOURCE,
            "nodeSizeBytes" to sizeBytes,
            "nodeSha256" to sha256,
            "nodeRequiredBytes" to REQUIRED_BYTES,
            "nodeBlockedReason" to blocked,
        )
    }

    private fun isComplete(node: Path): Boolean {
        for (dir in listOf(
            "", "bin", "lib", "lib/node_modules", "lib/node_modules/npm", "lib/node_modules/npm/bin",
            "lib/node_modules/corepack", "lib/node_modules/corepack/dist",
        )) {
            if (!Files.isDirectory(node.resolve(dir), NOFOLLOW_LINKS)) return false
        }
        val marker = node.resolve(MARKER)
        if (!Files.isRegularFile(marker, NOFOLLOW_LINKS) || Files.size(marker) != receipt.size.toLong()) return false
        val bytes = ByteArray(receipt.size)
        DataInputStream(Files.newInputStream(marker, NOFOLLOW_LINKS)).use { it.readFully(bytes) }
        if (!bytes.contentEquals(receipt)) return false
        val binary = node.resolve("bin/node")
        if (!executable(binary) || Files.size(binary) != nodeBytes) return false
        if (!Files.isRegularFile(node.resolve("lib/node_modules/npm/package.json"), NOFOLLOW_LINKS)) return false
        return links.all { (name, target) ->
            val path = node.resolve(name)
            Files.isSymbolicLink(path) && Files.readSymbolicLink(path).toString() == target &&
                executable(path.parent.resolve(target).normalize())
        }
    }

    private fun executable(file: Path): Boolean = Files.isRegularFile(file, NOFOLLOW_LINKS) &&
        Files.size(file) > 0 && OWNER_EXECUTE in Files.getPosixFilePermissions(file, NOFOLLOW_LINKS)

    fun install(filesDir: File, open: () -> InputStream) {
        val start = System.nanoTime()
        fun checkpoint() {
            if (Thread.currentThread().isInterrupted) throw InterruptedIOException("已取消准备 Node.js")
            check(System.nanoTime() - start < TimeUnit.MINUTES.toNanos(15)) { "准备 Node.js 超时，不会自动重试" }
        }
        checkpoint()
        val dest = destination(filesDir)
        check(Files.notExists(dest.node, NOFOLLOW_LINKS)) { "用户目录 .local/node 已存在，不会覆盖" }
        check(filesDir.usableSpace >= REQUIRED_BYTES) { "存储空间不足，准备 Node.js 至少需要 384 MiB" }

        // Outside the chroot; no partially downloaded archive or directory is put on PATH.
        val stage = Files.createTempDirectory(filesDir.toPath(), ".node-", ownerRwx)
        try {
            val local = Files.createDirectory(stage.resolve(".local"), ownerRwx)
            val node = local.resolve("node")
            val archive = stage.resolve("archive")
            // Read back from the same descriptor that received and verified the bytes.
            Files.newByteChannel(archive, setOf(CREATE_NEW, READ, WRITE, NOFOLLOW_LINKS), ownerRw).use { channel ->
                checkpoint()
                open().use { input -> verifyAndCopy(input, Channels.newOutputStream(channel), ::checkpoint) }
                checkpoint()
                channel.position(0)
                GZIPInputStream(Channels.newInputStream(channel), 64 * 1024).use { gzip ->
                    extract(node, gzip, ::checkpoint)
                }
            }
            Files.delete(archive)
            Files.newByteChannel(node.resolve(MARKER), setOf(CREATE_NEW, WRITE, NOFOLLOW_LINKS), ownerRw).use {
                Channels.newOutputStream(it).write(receipt)
            }
            check(isComplete(node)) { "Node.js 归档缺少可执行程序或 npm" }
            // Recheck after networking. Publish .local itself if it was absent so cancellation
            // cannot leave even an empty directory in the user's home. The bridge excludes chroot.
            check(destination(filesDir) == dest && Files.notExists(dest.node, NOFOLLOW_LINKS)) {
                "用户目录已变化，不会覆盖"
            }
            checkpoint()
            if (dest.hasLocal) Files.move(node, dest.node, ATOMIC_MOVE) else Files.move(local, dest.local, ATOMIC_MOVE)
        } finally {
            // walkFileTree deliberately does not follow links (including npm/npx).
            Files.walkFileTree(stage, object : SimpleFileVisitor<Path>() {
                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                    Files.delete(file)
                    return FileVisitResult.CONTINUE
                }

                override fun postVisitDirectory(dir: Path, exc: IOException?): FileVisitResult {
                    Files.delete(dir)
                    return FileVisitResult.CONTINUE
                }
            })
        }
    }

    private fun extract(node: Path, gzip: InputStream, checkpoint: () -> Unit) {
        val tar = object : FilterInputStream(gzip) {
            private var total = 0L
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                checkpoint()
                val count = super.read(buffer, offset, length)
                total += maxOf(count, 0)
                check(total <= MAX_TAR_BYTES) { "Node.js 解压数据过大" }
                return count
            }
        }
        val sink = NodeSink(node)
        RootfsTar.extract(tar, sink)
        // The shared reader stops at the first zero block. Check padding and gzip CRC too.
        val padding = ByteArray(4096)
        var zeros = 0
        while (true) {
            val n = tar.read(padding, 0, padding.size)
            if (n < 0) break
            check((0 until n).all { padding[it] == 0.toByte() }) { "Node.js 归档尾部异常" }
            zeros += n
        }
        check(zeros >= 512 && zeros % 512 == 0) { "Node.js 归档不完整" }
        sink.createLinks()
    }

    private fun verifyAndCopy(input: InputStream, output: OutputStream, checkpoint: () -> Unit) {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var copied = 0L
        while (true) {
            checkpoint()
            val n = input.read(buffer, 0, minOf(sizeBytes - copied + 1, buffer.size.toLong()).toInt())
            if (n < 0) break
            copied += n
            check(copied <= sizeBytes) { "Node.js 下载大小超出官方发布值" }
            digest.update(buffer, 0, n)
            output.write(buffer, 0, n)
        }
        check(copied == sizeBytes) { "Node.js 下载不完整" }
        check(digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) } == sha256) {
            "Node.js SHA-256 校验失败"
        }
    }
}

/** Node's tar lists parents before children. Never synthesize or overwrite a parent. */
private class NodeSink(private val root: Path) : RootfsTar.Sink {
    private val pending = mutableSetOf<String>()
    private val buffer = ByteArray(64 * 1024)
    private var entries = 0

    private fun target(path: String): Path {
        check(++entries <= 10_000 && path.length <= 512 && path.count { it == '/' } <= 24) { "Node.js 归档过大" }
        check(path == PREFIX || path.startsWith("$PREFIX/")) { "Node.js 归档根目录无效" }
        return if (path == PREFIX) root else root.resolve(path.removePrefix("$PREFIX/"))
    }

    override fun directory(path: String, mode: Int) {
        Files.createDirectory(target(path), ownerRwx)
    }

    override fun file(path: String, mode: Int, size: Long, data: InputStream) {
        val permissions = if (mode and 0b001_000_000 != 0) ownerRwx else ownerRw
        Files.newByteChannel(target(path), setOf(CREATE_NEW, WRITE, NOFOLLOW_LINKS), permissions).use { channel ->
            val output = Channels.newOutputStream(channel)
            var remaining = size
            while (remaining > 0) {
                val count = data.read(buffer, 0, buffer.size)
                check(count > 0) { "Node.js 文件不完整" }
                output.write(buffer, 0, count)
                remaining -= count
            }
        }
    }

    override fun symlink(path: String, targetPath: String) {
        target(path)
        val name = path.removePrefix("$PREFIX/")
        check(links[name] == targetPath && pending.add(name)) { "Node.js 归档包含非法符号链接" }
    }

    override fun hardlink(path: String, targetPath: String): Nothing = error("Node.js 归档不允许硬链接")

    fun createLinks() {
        check(pending == links.keys) { "Node.js 归档缺少入口链接" }
        for ((name, target) in links) {
            val path = root.resolve(name)
            val relative = root.fileSystem.getPath(target)
            check(Files.isRegularFile(path.parent.resolve(relative).normalize(), NOFOLLOW_LINKS)) { "Node.js 链接目标无效" }
            Files.createSymbolicLink(path, relative)
        }
    }
}
