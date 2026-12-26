package com.longu.ll

import android.system.Os
import android.system.OsConstants
import java.io.Closeable
import java.io.File
import java.io.FileDescriptor
import java.util.UUID

/** A single task's input capability. Neither the text nor exceptions from the
 * underlying write are retained or forwarded to the terminal output. */
internal class PtyInput(
    private val taskId: String,
    private val ready: () -> Boolean,
    private val writeOnce: (ByteArray) -> Int,
    private val release: () -> Unit,
) : Closeable {
    private var closed = false

    @Synchronized
    fun write(id: String, text: String, running: () -> Boolean): Boolean {
        require(valid(text)) { "输入须为 1 至 4096 个字符且不能包含 NUL。" }
        check(!closed && id == taskId && running()) { "没有匹配的运行中交互任务，未写入。" }
        check(runCatching { ready() }.getOrDefault(false)) { "交互终端尚未就绪，未写入。" }
        val bytes = text.toByteArray(Charsets.UTF_8)
        // A short nonblocking write may already have sent part of the text.
        // Never retry, not even the remainder, or echo the input in an error.
        val count = runCatching { writeOnce(bytes) }.getOrNull()
        check(count == bytes.size) { "终端输入写入失败或结果未知；不会自动重试。" }
        return true
    }

    @Synchronized
    override fun close() {
        if (closed) return
        closed = true
        release()
    }

    companion object {
        fun valid(text: String) = text.length in 1..4096 && '\u0000' !in text
    }
}

/** App-private channel independent of su's stdin, which is always closed.
 * The app pins a nonblocking writer before launch. The unprivileged shell
 * opens the reader and immediately unlinks the FIFO inside the chroot. */
internal object PtyFifo {
    fun open(rootfs: File, taskId: UUID): PtyInput {
        check(OsConstants.S_ISDIR(Os.lstat(rootfs.absolutePath).st_mode))
        val path = File(rootfs, ChrootRules.inputName(taskId)).absolutePath
        Os.mkfifo(path, 0b110_000_000)
        val original = Os.lstat(path)
        check(OsConstants.S_ISFIFO(original.st_mode) && original.st_uid == android.os.Process.myUid())
        fun unlinkIfOwned() {
            val current = Os.lstat(path)
            if (current.st_dev == original.st_dev && current.st_ino == original.st_ino) Os.remove(path)
        }
        var writer: FileDescriptor? = null
        try {
            val flags = OsConstants.O_CLOEXEC or OsConstants.O_NONBLOCK or OsConstants.O_NOFOLLOW
            // A temporary reader permits opening O_WRONLY without waiting for
            // the child. Drop it before launch so a dead child cannot accept input.
            val reader = Os.open(path, flags or OsConstants.O_RDONLY, 0)
            val fd = try {
                Os.open(path, flags or OsConstants.O_WRONLY, 0).also { writer = it }
            } finally {
                Os.close(reader)
            }
            val pinned = Os.fstat(fd)
            check(pinned.st_dev == original.st_dev && pinned.st_ino == original.st_ino)
            return PtyInput(
                taskId.toString(),
                ready = { Os.fstat(fd).st_nlink == 0L },
                writeOnce = { bytes -> Os.write(fd, bytes, 0, bytes.size) },
                release = {
                    try {
                        // su denial or failed setup: the child never unlinked it.
                        if (Os.fstat(fd).st_nlink != 0L) unlinkIfOwned()
                    } finally {
                        Os.close(fd)
                    }
                },
            )
        } catch (error: Exception) {
            writer?.let { runCatching { Os.close(it) } }
            runCatching { unlinkIfOwned() }
            throw error
        }
    }
}
