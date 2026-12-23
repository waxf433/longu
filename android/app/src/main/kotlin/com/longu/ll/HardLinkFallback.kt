package com.longu.ll

import java.io.InputStream
import java.io.OutputStream

/** Per-extraction budget: the tar payload does not include bytes duplicated by denied links. */
internal class HardLinkFallback(private val eacces: Int, private val eperm: Int) {
    private var remainingBytes = RootfsTar.MAX_TOTAL_BYTES
    private var remainingFiles = RootfsTar.MAX_ENTRIES

    fun canCopy(errno: Int): Boolean = errno == eacces || errno == eperm

    fun reserveFile(size: Long) {
        if (remainingFiles == 0 || size !in 0..RootfsTar.MAX_FILE_BYTES || size > remainingBytes) {
            throw RootfsTar.InvalidArchive("Rootfs including hard links exceeds extraction limits")
        }
        remainingFiles--
        remainingBytes -= size
    }

    fun copyExact(input: InputStream, output: OutputStream, size: Long) {
        val buffer = ByteArray(8192)
        var remaining = size
        while (remaining > 0) {
            val count = input.read(buffer, 0, minOf(remaining, buffer.size.toLong()).toInt())
            check(count > 0) { "硬链接源文件不完整" }
            output.write(buffer, 0, count)
            remaining -= count
        }
        check(input.read() == -1) { "硬链接源文件已变更" }
    }
}
