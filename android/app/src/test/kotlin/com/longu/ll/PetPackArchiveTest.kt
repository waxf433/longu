package com.longu.ll

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class PetPackArchiveTest {
    private val manifest = "{\"formatVersion\":1}".toByteArray()

    @Test fun acceptsRootManifestAndAllowedImageFormats() = archive(
        "pet.json" to manifest, "frames/" to byteArrayOf(), "frames/a.PNG" to byteArrayOf(1),
        "b.jpg" to byteArrayOf(2), "c.jpeg" to byteArrayOf(3), "d.webp" to byteArrayOf(4)
    ) { file ->
        val result = PetPackArchive.scan(file)
        assertArrayEquals(manifest, result.manifest)
        assertEquals(4, result.images.size)
        assertArrayEquals(byteArrayOf(1), result.images["frames/a.PNG"])
    }

    @Test fun rejectsTraversalAbsoluteAndNonPortablePaths() {
        listOf("../outside.png", "frames/../../outside.png", "/outside.png", "C:/a.png", "frames\\a.png",
            "a//b.png", "./a.png", "frames/./a.png", "a/../b.png", "a\u0000.png").forEach { path ->
            rejected(path) { PetPackRules.validatePath(path) }
        }
    }

    @Test fun scannerRejectsTraversalWithoutCreatingFiles() = archive(
        "pet.json" to manifest, "../escaped.png" to byteArrayOf(1)
    ) { file ->
        rejected { PetPackArchive.scan(file) }
        assertFalse(File(file.parentFile, "escaped.png").exists())
    }

    @Test fun rejectsCaseInsensitiveDuplicates() = archive(
        "pet.json" to manifest, "frames/a.png" to byteArrayOf(1), "Frames/A.PNG" to byteArrayOf(2)
    ) { file -> rejected { PetPackArchive.scan(file) } }

    @Test fun rejectsFileDirectoryNameCollision() = archive(
        "pet.json" to manifest, "a.png/" to byteArrayOf(), "A.PNG" to byteArrayOf(2)
    ) { file -> rejected { PetPackArchive.scan(file) } }

    @Test fun rejectsDirectoryPayload() = archive(
        "pet.json" to manifest, "frames/" to byteArrayOf(1)
    ) { file -> rejected { PetPackArchive.scan(file) } }

    @Test fun rejectsScriptXmlAndUnknownResources() {
        listOf("run.js", "script.sh", "config.xml", "README.txt", "a.svg", "a.png.exe", "other/pet.json", "PET.JSON").forEach { path ->
            archive("pet.json" to manifest, path to byteArrayOf(1)) { file ->
                rejected(path) { PetPackArchive.scan(file) }
            }
        }
    }

    @Test fun requiresManifestAtRoot() = archive("frames/a.png" to byteArrayOf(1)) { file ->
        rejected { PetPackArchive.scan(file) }
    }

    @Test fun allowsExactly64ImagesAndRejects65() {
        val images = (0 until 64).map { "frames/$it.png" to byteArrayOf(1) }
        archive(*((listOf("pet.json" to manifest) + images).toTypedArray())) { file ->
            assertEquals(64, PetPackArchive.scan(file).images.size)
        }
        archive(*((listOf("pet.json" to manifest) + images + ("extra.png" to byteArrayOf(1))).toTypedArray())) { file ->
            rejected { PetPackArchive.scan(file) }
        }
    }

    @Test fun entryLimitIncludesDirectories() {
        val entries = listOf("pet.json" to manifest) + (0 until 95).map { "d$it/" to byteArrayOf() }
        archive(*entries.toTypedArray()) { file -> assertEquals(0, PetPackArchive.scan(file).images.size) }
        archive(*(entries + ("extra/" to byteArrayOf())).toTypedArray()) { file ->
            rejected { PetPackArchive.scan(file) }
        }
    }

    @Test fun imageFileLimitUsesUncompressedSize() {
        archive("pet.json" to manifest, "a.png" to ByteArray(PetPackRules.MAX_FILE_BYTES)) { file ->
            assertEquals(PetPackRules.MAX_FILE_BYTES, PetPackArchive.scan(file).images.getValue("a.png").size)
        }
        archive("pet.json" to manifest, "a.png" to ByteArray(PetPackRules.MAX_FILE_BYTES + 1)) { file ->
            assertTrue(file.length() < 8192)
            rejected { PetPackArchive.scan(file) }
        }
    }

    @Test fun limitsManifestBeforeParsing() = archive(
        "pet.json" to ByteArray(PetPackRules.MAX_MANIFEST_BYTES + 1)
    ) { file -> rejected { PetPackArchive.scan(file) } }

    @Test fun rejectsAggregateDecompressionBomb() {
        val frame = ByteArray(PetPackRules.MAX_FILE_BYTES)
        val entries = listOf("pet.json" to manifest) + (0 until 12).map { "$it.png" to frame }
        archive(*entries.toTypedArray()) { file ->
            assertTrue(file.length() < 100_000)
            rejected { PetPackArchive.scan(file) }
        }
    }

    @Test fun zipCopyStopsAtCompressedLimit() {
        val directory = Files.createTempDirectory("pet-pack-copy-test").toFile()
        val file = File(directory, "source.zip")
        var supplied = 0L
        val generated = object : InputStream() {
            override fun read(): Int { supplied++; return 0 }
            override fun read(bytes: ByteArray, off: Int, len: Int): Int {
                bytes.fill(0, off, off + len)
                supplied += len
                return len
            }
        }
        try {
            rejected { PetPackArchive.copyZip(generated, file) }
            assertTrue(file.length() <= PetPackRules.MAX_ZIP_BYTES)
            assertTrue(supplied <= PetPackRules.MAX_ZIP_BYTES + 8192L)
        } finally { file.delete(); directory.delete() }
    }

    @Test fun acceptsExactlyCompressedLimitAndRejectsOversizeArchive() {
        val directory = Files.createTempDirectory("pet-pack-boundary-test").toFile()
        val file = File(directory, "source.zip")
        try {
            PetPackArchive.copyZip(ByteArrayInputStream(ByteArray(PetPackRules.MAX_ZIP_BYTES)), file)
            assertEquals(PetPackRules.MAX_ZIP_BYTES.toLong(), file.length())
            java.io.RandomAccessFile(file, "rw").use { it.setLength(PetPackRules.MAX_ZIP_BYTES + 1L) }
            rejected { PetPackArchive.scan(file) }
        } finally { file.delete(); directory.delete() }
    }

    @Test fun rejectsInvalidZipAndHonorsCancellation() {
        val directory = Files.createTempDirectory("pet-pack-invalid-test").toFile()
        val file = File(directory, "source.zip").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        try {
            try { PetPackArchive.scan(file); throw AssertionError("Invalid ZIP accepted") }
            catch (_: java.util.zip.ZipException) { }
            Thread.currentThread().interrupt()
            try {
                PetPackArchive.copyZip(ByteArrayInputStream(manifest), file)
                throw AssertionError("Interrupted import accepted")
            } catch (_: java.io.InterruptedIOException) { }
            finally { Thread.interrupted() }
        } finally { file.delete(); directory.delete() }
    }

    @Test fun durationRequiresIntegerAndBoundedValues() {
        assertEquals(50, PetPackRules.duration(50))
        assertEquals(2000, PetPackRules.duration(2000L))
        listOf<Number>(49, 2001, -1, 50.5, Double.NaN, Double.POSITIVE_INFINITY).forEach { value ->
            rejected { PetPackRules.duration(value) }
        }
    }

    @Test fun rejectsDeepManifestBeforeRecursiveJsonParsing() {
        PetPackRules.validateManifestStructure(("[".repeat(16) + "0" + "]".repeat(16)).toByteArray())
        rejected {
            PetPackRules.validateManifestStructure(("[".repeat(20_000) + "0" + "]".repeat(20_000)).toByteArray())
        }
        rejected { PetPackRules.validateManifestStructure("{\"name\":\"unfinished".toByteArray()) }
        rejected { PetPackRules.validateManifestStructure("{'name':'legacy'}".toByteArray()) }
        rejected { PetPackRules.validateManifestStructure("{/* comment */}".toByteArray()) }
        rejected { PetPackRules.validateManifestStructure("""{"x":a", "y":[[[0]]], "z":b"}""".toByteArray()) }
    }

    @Test fun manifestDepthScanIgnoresQuotedAndEscapedBrackets() {
        PetPackRules.validateManifestStructure("""{"name":"[[[{}]]][[", "author":"a\"[{\\]"}""".toByteArray())
        PetPackRules.validateManifestStructure("""{"name":"小芽龙", "animations":{"idle":[{"file":"a.png","durationMs":100}]}}""".toByteArray())
    }

    private fun archive(vararg entries: Pair<String, ByteArray>, block: (File) -> Unit) {
        val directory = Files.createTempDirectory("pet-pack-test").toFile()
        val file = File(directory, "source.zip")
        try {
            ZipOutputStream(file.outputStream()).use { zip ->
                entries.forEach { (name, bytes) ->
                    zip.putNextEntry(ZipEntry(name))
                    zip.write(bytes)
                    zip.closeEntry()
                }
            }
            block(file)
        } finally { file.delete(); directory.delete() }
    }

    private fun rejected(label: String = "invalid input", block: () -> Unit) {
        try { block(); throw AssertionError("Accepted $label") }
        catch (_: IllegalArgumentException) { }
    }
}
