package com.longu.ll

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class RootfsTarTest {
    private class RecordingSink : RootfsTar.Sink {
        val entries = mutableListOf<String>()
        val files = mutableMapOf<String, String>()

        override fun directory(path: String, mode: Int) {
            entries += "d:$path:${mode.toString(8)}"
        }

        override fun file(path: String, mode: Int, size: Long, data: InputStream) {
            val bytes = data.readBytes()
            files[path] = String(bytes, Charsets.UTF_8)
            entries += "f:$path:$size:${bytes.size}:${mode.toString(8)}"
        }

        override fun symlink(path: String, targetPath: String) {
            entries += "l:$path->$targetPath"
        }

        override fun hardlink(path: String, targetPath: String) {
            entries += "h:$path->$targetPath"
        }
    }

    private fun putString(header: ByteArray, offset: Int, length: Int, value: String) {
        val bytes = value.toByteArray(Charsets.UTF_8)
        val count = minOf(bytes.size, length)
        System.arraycopy(bytes, 0, header, offset, count)
    }

    private fun putOctal(header: ByteArray, offset: Int, length: Int, value: Long) {
        val text = java.lang.Long.toOctalString(value).padStart(length - 1, '0')
        putString(header, offset, length - 1, text)
        header[offset + length - 1] = 0
    }

    private fun header(
        name: String,
        type: Char,
        mode: Int = 0b111_101_101,
        size: Long = 0,
        link: String = "",
    ): ByteArray {
        val header = ByteArray(512)
        putString(header, 0, 100, name)
        putOctal(header, 100, 8, mode.toLong())
        putOctal(header, 108, 8, 0)
        putOctal(header, 116, 8, 0)
        putOctal(header, 124, 12, size)
        putOctal(header, 136, 12, 0)
        for (index in 148 until 156) header[index] = ' '.code.toByte()
        header[156] = type.code.toByte()
        putString(header, 157, 100, link)
        putString(header, 257, 6, "ustar\u0000")
        putString(header, 263, 2, "00")
        var sum = 0L
        for (byte in header) sum += (byte.toInt() and 0xFF).toLong()
        val checksum = java.lang.Long.toOctalString(sum).padStart(6, '0') + "\u0000 "
        putString(header, 148, 8, checksum)
        return header
    }

    private fun entry(
        name: String,
        type: Char,
        content: String = "",
        mode: Int = 0b111_101_101,
        link: String = "",
    ): ByteArray {
        val data = content.toByteArray(Charsets.UTF_8)
        val out = ByteArrayOutputStream()
        out.write(header(name, type, mode, data.size.toLong(), link))
        out.write(data)
        out.write(ByteArray((512 - (data.size % 512)) % 512))
        return out.toByteArray()
    }

    private fun gzip(raw: ByteArray): InputStream {
        val compressed = ByteArrayOutputStream()
        GZIPOutputStream(compressed).use { it.write(raw) }
        return GZIPInputStream(ByteArrayInputStream(compressed.toByteArray()))
    }

    private fun archive(vararg entries: ByteArray): InputStream {
        val raw = ByteArrayOutputStream()
        entries.forEach { raw.write(it) }
        raw.write(ByteArray(1024))
        return gzip(raw.toByteArray())
    }

    private fun paxRecord(key: String, value: String): String {
        val body = " $key=$value\n"
        var length = body.length + 1
        while (true) {
            val candidate = body.length + length.toString().length
            if (candidate == length) break
            length = candidate
        }
        return "$length$body"
    }

    private fun expectInvalid(vararg entries: ByteArray) {
        try {
            RootfsTar.extract(archive(*entries), RecordingSink())
            fail("Expected InvalidArchive")
        } catch (_: RootfsTar.InvalidArchive) {
        }
    }

    @Test
    fun regularDirectorySymlinkAndHardlinkAreParsed() {
        val sink = RecordingSink()
        RootfsTar.extract(
            archive(
                entry("etc/", '5', mode = 0b111_101_101),
                entry("etc/alpine-release", '0', "3.25.1\n", mode = 0b110_100_100),
                entry("bin/busybox", '0', "bb", mode = 0b111_101_101),
                entry("bin/sh", '2', link = "/bin/busybox"),
                entry("bin/busybox2", '1', link = "bin/busybox"),
            ),
            sink,
        )
        assertEquals(
            listOf(
                "d:etc:755",
                "f:etc/alpine-release:7:7:644",
                "f:bin/busybox:2:2:755",
                "l:bin/sh->/bin/busybox",
                "h:bin/busybox2->bin/busybox",
            ),
            sink.entries,
        )
        assertEquals("3.25.1\n", sink.files["etc/alpine-release"])
    }

    @Test
    fun pathTraversalAndAbsolutePathsAreRejected() {
        expectInvalid(entry("../evil", '0', "x"))
        expectInvalid(entry("/etc/passwd", '0', "x"))
        expectInvalid(entry("a/../../b", '0', "x"))
    }

    @Test
    fun symlinkTraversalIsRejected() {
        expectInvalid(
            entry("link", '2', link = "/tmp"),
            entry("link/evil", '0', "x"),
        )
        expectInvalid(
            entry("link", '2', link = "/tmp"),
            entry("link", '0', "x"),
        )
    }

    @Test
    fun hardLinksOnlyUsePreviouslyExtractedRegularFilesWithoutTraversingSymlinks() {
        val file = entry("source", '0', "data")
        val symlink = entry("alias", '2', link = "source")
        expectInvalid(entry("copy", '1', link = "missing"))
        expectInvalid(file, symlink, entry("copy", '1', link = "alias"))
        expectInvalid(file, symlink, entry("alias/copy", '1', link = "source"))
        expectInvalid(file, symlink, entry("alias", '1', link = "source"))
        expectInvalid(file, entry("copy", '1', link = "../source"))
    }

    @Test
    fun paxAndGnuLongNamesAreSupported() {
        val longPath = "very/long/" + "a".repeat(150)
        val paxSink = RecordingSink()
        RootfsTar.extract(
            archive(
                entry("PaxHeaders/x", 'x', paxRecord("path", longPath)),
                entry("placeholder", '0', "data"),
            ),
            paxSink,
        )
        assertEquals("data", paxSink.files[longPath])

        val gnuSink = RecordingSink()
        RootfsTar.extract(
            archive(
                entry("././@LongLink", 'L', longPath + "\u0000"),
                entry("placeholder", '0', "data"),
            ),
            gnuSink,
        )
        assertEquals("data", gnuSink.files[longPath])
    }

    @Test
    fun deviceNodesAreSkipped() {
        val sink = RecordingSink()
        RootfsTar.extract(
            archive(
                entry("dev/null", '3'),
                entry("dev/fifo", '6'),
                entry("ok.txt", '0', "ok"),
            ),
            sink,
        )
        assertEquals(listOf("f:ok.txt:2:2:755"), sink.entries)
    }

    @Test
    fun invalidChecksumIsRejected() {
        val bad = header("bad", '0', size = 1)
        bad[0] = 'X'.code.toByte()
        expectInvalid(bad)
    }

    @Test
    fun truncatedFileDataIsRejected() {
        val out = ByteArrayOutputStream()
        out.write(header("file", '0', size = 10))
        out.write("abc".toByteArray())
        try {
            RootfsTar.extract(gzip(out.toByteArray()), RecordingSink())
            fail("Expected InvalidArchive")
        } catch (_: RootfsTar.InvalidArchive) {
        }
    }

    @Test
    fun oversizedFileIsRejectedBeforeReadingData() {
        val out = ByteArrayOutputStream()
        out.write(header("huge", '0', size = RootfsTar.MAX_FILE_BYTES + 1))
        try {
            RootfsTar.extract(gzip(out.toByteArray()), RecordingSink())
            fail("Expected InvalidArchive")
        } catch (_: RootfsTar.InvalidArchive) {
        }
    }

    @Test
    fun normalizePathDropsDotSegmentsAndRejectsEscapes() {
        assertEquals("", RootfsTar.normalizePath("."))
        assertEquals("a/b", RootfsTar.normalizePath("./a/./b"))
        assertEquals("a/b", RootfsTar.normalizePath("a//b"))
        try {
            RootfsTar.normalizePath("a/../b")
            fail("Expected InvalidArchive")
        } catch (_: RootfsTar.InvalidArchive) {
        }
    }

    @Test
    fun endOfArchiveAndEmptyInputAreAccepted() {
        val sink = RecordingSink()
        RootfsTar.extract(gzip(ByteArray(1024)), sink)
        assertTrue(sink.entries.isEmpty())
        RootfsTar.extract(ByteArrayInputStream(ByteArray(0)), sink)
        assertFalse(sink.entries.isNotEmpty())
    }
}
