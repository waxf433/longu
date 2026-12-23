package com.longu.ll

import android.os.Build
import android.os.StatFs
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.security.MessageDigest
import java.util.zip.GZIPInputStream

/**
 * Verifies, extracts and activates an Ubuntu Base ARM64 rootfs inside the app's
 * private directory. No Root is required: the rootfs is app-owned and the
 * user projects live outside it so an update never deletes them.
 */
object RootfsInstaller {
    const val METADATA_RELATIVE = "etc/dragonbone-rootfs.properties"
    const val USER_NAME = "dragon"
    const val MAX_ARCHIVE_BYTES = 128L * 1024 * 1024
    private const val MIN_FREE_MARGIN_BYTES = 256L * 1024 * 1024

    fun environment(filesDir: File): Map<String, Any?> {
        val linux = File(filesDir, "linux")
        val rootfs = File(linux, "rootfs")
        val downloads = File(linux, "downloads")
        val projects = File(linux, "projects")
        val stats = StatFs(filesDir.path)
        val metadata = readMetadata(rootfs)
        val installed =
            rootfs.isDirectory && File(rootfs, "bin/bash").isFile && metadata.isNotEmpty()
        val abis = Build.SUPPORTED_ABIS.toList()
        val supported = abis.any { it == "arm64-v8a" || it == "aarch64" }
        return mapOf(
            "filesDir" to filesDir.absolutePath,
            "rootfsDir" to rootfs.absolutePath,
            "downloadsDir" to downloads.absolutePath,
            "projectsDir" to projects.absolutePath,
            "freeBytes" to stats.availableBytes,
            "totalBytes" to stats.totalBytes,
            "rootfsBytes" to directorySize(rootfs),
            "downloadsBytes" to directorySize(downloads),
            "projectsBytes" to directorySize(projects),
            "projectCount" to (projects.listFiles()?.count { it.isDirectory } ?: 0),
            "appUid" to android.os.Process.myUid(),
            "abis" to abis,
            "supported" to supported,
            "rootfsInstalled" to installed,
            "rootfsVersion" to metadata["version"],
            "rootfsSha256" to metadata["sha256"],
            "rootfsSource" to metadata["source"],
            "rootfsInstalledAt" to metadata["installedAt"]?.toLongOrNull(),
        )
    }

    fun install(
        filesDir: File,
        archive: File,
        version: String,
        expectedSha256: String,
        sourceUrl: String,
    ): Map<String, Any?> {
        if (version.isBlank() || version.length > 64 ||
            !version.matches(Regex("[0-9A-Za-z._-]+"))
        ) {
            throw IllegalArgumentException("版本号无效")
        }
        if (!expectedSha256.matches(Regex("[0-9a-fA-F]{64}"))) {
            throw IllegalArgumentException("校验值无效")
        }
        val linuxDir = File(filesDir, "linux")
        val downloadsDir = File(linuxDir, "downloads")
        val rootfs = File(linuxDir, "rootfs")
        if (isMounted(rootfs)) throw IllegalStateException("Linux 环境正在使用，请先清理挂载")
        val canonicalArchive = archive.canonicalFile
        if (canonicalArchive.parentFile != downloadsDir.canonicalFile) {
            throw IllegalArgumentException("rootfs 下载文件位置无效")
        }
        if (!canonicalArchive.isFile) throw IllegalArgumentException("找不到 rootfs 下载文件")
        if (canonicalArchive.length() > MAX_ARCHIVE_BYTES) {
            throw IllegalArgumentException("rootfs 下载文件过大")
        }
        val actualSha = sha256(canonicalArchive)
        if (!actualSha.equals(expectedSha256, ignoreCase = true)) {
            canonicalArchive.delete()
            throw IllegalArgumentException("SHA-256 校验失败，已保留原有环境")
        }
        val stats = StatFs(filesDir.path)
        if (stats.availableBytes < MIN_FREE_MARGIN_BYTES) {
            throw IllegalStateException("存储空间不足，无法安装 rootfs")
        }
        val staging = File(linuxDir, "rootfs.staging.${System.nanoTime()}")
        if (!staging.mkdirs()) throw IllegalStateException("无法创建 rootfs 临时目录")
        try {
            val sink = InstallerSink(staging)
            GZIPInputStream(BufferedInputStream(FileInputStream(canonicalArchive))).use { gzip ->
                RootfsTar.extract(gzip, sink)
            }
            if (!File(staging, "bin/bash").isFile) {
                throw IllegalArgumentException("rootfs 缺少 bin/bash")
            }
            val osRelease = File(staging, "etc/os-release")
            if (!osRelease.isFile || !osRelease.readText().contains("Ubuntu", ignoreCase = true)) {
                throw IllegalArgumentException("rootfs 不是 Ubuntu Base")
            }
            configureUser(staging)
            writeMetadata(staging, version, actualSha, sourceUrl)
            val old = File(linuxDir, "rootfs.old.${System.nanoTime()}")
            var movedOld = false
            if (rootfs.exists()) {
                if (!rootfs.renameTo(old)) throw IllegalStateException("无法移动旧 rootfs")
                movedOld = true
            }
            if (!staging.renameTo(rootfs)) {
                if (movedOld) old.renameTo(rootfs)
                throw IllegalStateException("无法启用新 rootfs，已保留原有环境")
            }
            if (movedOld) deleteRecursively(old)
            return mapOf(
                "version" to version,
                "sha256" to actualSha,
                "installedAt" to System.currentTimeMillis(),
                "rootfsPath" to rootfs.absolutePath,
            )
        } catch (error: Exception) {
            deleteRecursively(staging)
            throw error
        }
    }

    fun uninstall(filesDir: File, deleteProjects: Boolean): List<String> {
        val linux = File(filesDir, "linux")
        val rootfs = File(linux, "rootfs")
        if (isMounted(rootfs)) throw IllegalStateException("Linux 环境正在使用，请先清理挂载")
        val removed = mutableListOf<String>()
        if (rootfs.exists()) {
            deleteRecursively(rootfs)
            removed.add(rootfs.absolutePath)
        }
        val downloads = File(linux, "downloads")
        if (downloads.exists()) {
            deleteRecursively(downloads)
            removed.add(downloads.absolutePath)
        }
        if (deleteProjects) {
            val projects = File(linux, "projects")
            if (projects.exists()) {
                deleteRecursively(projects)
                removed.add(projects.absolutePath)
            }
        }
        if (linux.isDirectory && linux.list()?.isEmpty() == true) linux.delete()
        return removed
    }

    fun isMounted(rootfs: File): Boolean {
        val prefix = rootfs.absolutePath
        return try {
            File("/proc/mounts").readLines().any { line ->
                val fields = line.split(' ')
                val mountPoint = fields.getOrNull(1)?.replace("\\040", " ")
                mountPoint != null && (mountPoint == prefix || mountPoint.startsWith("$prefix/"))
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun configureUser(rootfs: File) {
        val uid = android.os.Process.myUid()
        val gid = Os.getgid()
        val passwd = File(rootfs, "etc/passwd")
        val passwdLines = (if (passwd.isFile) passwd.readLines() else listOf("root:x:0:0:root:/root:/bin/sh"))
            .filter { !it.startsWith("$USER_NAME:") }
        passwd.writeText(
            (passwdLines + "$USER_NAME:x:$uid:$gid:Dragonbone:/home/dragon:/bin/bash").joinToString("\n") + "\n",
        )
        val group = File(rootfs, "etc/group")
        val groupLines = (if (group.isFile) group.readLines() else listOf("root:x:0:"))
            .filter { !it.startsWith("$USER_NAME:") }
        group.writeText((groupLines + "$USER_NAME:x:$gid:").joinToString("\n") + "\n")
        for (path in listOf("home/dragon", "home/dragon/projects", "proc", "tmp", "dev")) {
            val directory = File(rootfs, path)
            if (!directory.isDirectory) directory.mkdirs()
        }
        val resolv = File(rootfs, "etc/resolv.conf")
        try {
            val stat = Os.lstat(resolv.absolutePath)
            if (OsConstants.S_ISLNK(stat.st_mode)) resolv.delete()
        } catch (_: Exception) {
        }
        if (resolv.isDirectory) deleteRecursively(resolv)
        val servers = androidDnsServers().ifEmpty { listOf("1.1.1.1", "8.8.8.8") }
        resolv.writeText(
            servers.joinToString("\n") { "nameserver $it" } + "\n",
        )
    }

    private fun androidDnsServers(): List<String> {
        val servers = mutableListOf<String>()
        for (index in 1..4) {
            val value = try {
                val process = ProcessBuilder("getprop", "net.dns$index").start()
                val text = process.inputStream.bufferedReader().readText().trim()
                process.waitFor()
                text
            } catch (_: Exception) {
                ""
            }
            if (value.isNotEmpty() && value.matches(Regex("[0-9a-fA-F:.]+")) && value !in servers) {
                servers.add(value)
            }
        }
        return servers
    }

    private fun writeMetadata(rootfs: File, version: String, sha256: String, source: String) {
        val file = File(rootfs, METADATA_RELATIVE)
        file.parentFile?.mkdirs()
        file.writeText(
            "version=$version\nsha256=$sha256\nsource=${source.replace("\n", " ")}\n" +
                "installedAt=${System.currentTimeMillis()}\n",
        )
    }

    private fun readMetadata(rootfs: File): Map<String, String> {
        val file = File(rootfs, METADATA_RELATIVE)
        if (!file.isFile) return emptyMap()
        return try {
            val result = LinkedHashMap<String, String>()
            for (line in file.readLines()) {
                val equals = line.indexOf('=')
                if (equals > 0) result[line.substring(0, equals)] = line.substring(equals + 1)
            }
            result
        } catch (_: Exception) {
            emptyMap()
        }
    }

    private fun directorySize(file: File): Long {
        if (!file.exists()) return 0
        val stat = try {
            Os.lstat(file.absolutePath)
        } catch (_: Exception) {
            return 0
        }
        if (OsConstants.S_ISLNK(stat.st_mode)) return 0
        if (!OsConstants.S_ISDIR(stat.st_mode)) return stat.st_size
        var total = 0L
        file.listFiles()?.forEach { total += directorySize(it) }
        return total
    }

    private fun deleteRecursively(file: File) {
        val stat = try {
            Os.lstat(file.absolutePath)
        } catch (_: Exception) {
            return
        }
        if (OsConstants.S_ISDIR(stat.st_mode)) {
            file.listFiles()?.forEach { deleteRecursively(it) }
        }
        file.delete()
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    }

    private class InstallerSink(private val root: File) : RootfsTar.Sink {
        private val rootPath = root.absolutePath
        private val hardLinks = HardLinkFallback(OsConstants.EACCES, OsConstants.EPERM)

        override fun directory(path: String, mode: Int) {
            val target = target(path)
            if (target.exists() && !target.isDirectory) target.delete()
            if (!target.isDirectory && !target.mkdirs()) {
                throw IllegalStateException("无法创建目录: $path")
            }
            chmod(target, (mode and 0x1FF) or 0x1C0)
        }

        override fun file(path: String, mode: Int, size: Long, data: InputStream) {
            hardLinks.reserveFile(size)
            val target = target(path)
            target.parentFile?.let {
                if (!it.isDirectory && !it.mkdirs()) throw IllegalStateException("无法创建父目录: $path")
            }
            if (target.isDirectory) throw IllegalStateException("文件路径是目录: $path")
            FileOutputStream(target).use { output ->
                val buffer = ByteArray(8192)
                var remaining = size
                while (remaining > 0) {
                    val count = data.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                    if (count < 0) throw IllegalStateException("rootfs 数据不完整")
                    output.write(buffer, 0, count)
                    remaining -= count
                }
            }
            val permissions = (mode and 0x1FF).let { if (it == 0) 0b110_100_100 else it }
            chmod(target, permissions)
        }

        override fun symlink(path: String, targetPath: String) {
            val link = target(path)
            link.parentFile?.let {
                if (!it.isDirectory && !it.mkdirs()) throw IllegalStateException("无法创建父目录: $path")
            }
            if (link.exists()) link.delete()
            Os.symlink(targetPath, link.absolutePath)
        }

        override fun hardlink(path: String, targetPath: String) {
            val link = target(path)
            val source = target(targetPath)
            link.parentFile?.let {
                if (!it.isDirectory && !it.mkdirs()) throw IllegalStateException("无法创建父目录: $path")
            }
            val original = Os.lstat(source.absolutePath)
            check(OsConstants.S_ISREG(original.st_mode)) { "硬链接源不是普通文件: $targetPath" }
            try {
                Os.link(source.absolutePath, link.absolutePath)
                hardLinks.reserveFile(0)
                return
            } catch (error: ErrnoException) {
                if (!hardLinks.canCopy(error.errno)) throw error
            }

            // RootfsTar checks parent components. Pin the leaves too: never reopen by
            // path after checking the source or creating the destination.
            val input = Os.open(source.absolutePath, OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_NONBLOCK, 0)
            try {
                val stat = Os.fstat(input)
                check(OsConstants.S_ISREG(stat.st_mode) && stat.st_dev == original.st_dev && stat.st_ino == original.st_ino) {
                    "硬链接源已变更: $targetPath"
                }
                hardLinks.reserveFile(stat.st_size)
                val flags = OsConstants.O_WRONLY or OsConstants.O_CREAT or OsConstants.O_EXCL or OsConstants.O_NOFOLLOW
                val output = Os.open(link.absolutePath, flags, 0b110_000_000)
                try {
                    // Android's FileDescriptor stream constructors do not own the fd.
                    hardLinks.copyExact(FileInputStream(input), FileOutputStream(output), stat.st_size)
                    Os.fchmod(output, stat.st_mode and 0x1FF)
                } finally {
                    Os.close(output)
                }
            } finally {
                Os.close(input)
            }
        }

        private fun target(path: String): File {
            val file = File(root, path)
            val absolute = file.absolutePath
            if (absolute != rootPath && !absolute.startsWith("$rootPath/")) {
                throw IllegalArgumentException("路径越界")
            }
            return file
        }

        private fun chmod(file: File, mode: Int) {
            try {
                Os.chmod(file.absolutePath, mode)
            } catch (_: Exception) {
            }
        }
    }
}
