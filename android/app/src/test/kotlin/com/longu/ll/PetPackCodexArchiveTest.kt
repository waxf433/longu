package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** ZIP-format checks only; manifest values and decoded image dimensions have separate validators. */
class PetPackCodexArchiveTest {
    private val manifest = """{"id":"deepseek-whale-v2","displayName":"蓝色大肥鱼桌宠 V2.0.6","spriteVersionNumber":2,"spritesheetPath":"spritesheet.webp"}"""
        .toByteArray(Charsets.UTF_8)
    private val sheet = byteArrayOf(1, 2, 3, 4)

    @Test fun detectsCodexAtRootOrInsideOneWrapperAndPreservesRelativeReferences() {
        for (root in listOf("", "蓝色大肥鱼/")) {
            val entries = mutableListOf<Pair<String, ByteArray>>()
            if (root.isNotEmpty()) entries.add(root to byteArrayOf())
            entries.add(root + "pet.json" to manifest)
            entries.add(root + "spritesheet.webp" to sheet)
            entries.add(root + "spritesheet-web.webp" to byteArrayOf(5))
            archive(*entries.toTypedArray()) { file ->
                val result = PetPackArchive.scan(file)
                assertEquals("codex", result.format)
                assertArrayEquals(manifest, result.manifest)
                assertEquals(setOf("spritesheet.webp", "spritesheet-web.webp"), result.images.keys)
                assertArrayEquals(sheet, result.images.getValue("spritesheet.webp"))
                assertNull(result.behaviors)
            }
        }
    }

    @Test fun keepsDragonboneRootManifestDetectionDistinctFromCodex() = archive(
        "pet.json" to """{"formatVersion":1}""".toByteArray(), "sheet.png" to sheet
    ) { file -> assertEquals("dragonbone", PetPackArchive.scan(file).format) }

    @Test fun allowsOnlyKnownNotesAndSafePngOrWebpSheetNames() {
        for (root in listOf("", "Pack/")) archive(
            root + "pet.json" to manifest,
            root + "spritesheet.webp" to sheet,
            root + "sheet_2.PNG" to sheet,
            root + "README.md" to byteArrayOf(6),
            root + "readme.txt" to byteArrayOf(7),
            root + "LICENSE" to byteArrayOf(8),
            root + "license.txt" to byteArrayOf(9),
            root + "license.md" to byteArrayOf(10),
            root + "ASSET_LICENSE.md" to byteArrayOf(11)
        ) { file ->
            val result = PetPackArchive.scan(file)
            assertEquals("codex", result.format)
            assertEquals(setOf("spritesheet.webp", "sheet_2.PNG"), result.images.keys)
        }
    }

    @Test fun rejectsUnsafePathsWithoutExtractingTheirPayloads() {
        for (path in listOf("../escaped.png", "/escaped.png", "C:/escaped.png", "a\\escaped.png", "a//b.png",
            "./sheet.png", "a/../sheet.png", "a\u0000.png")) {
            archive("pet.json" to manifest, "spritesheet.webp" to sheet, path to sheet) { file ->
                rejected(path) { PetPackArchive.scan(file) }
                assertFalse(File(file.parentFile, "escaped.png").exists())
            }
        }
    }

    @Test fun rejectsUnknownExecutableNestedAndUnsupportedImageResources() {
        for (path in listOf("run.js", "script.sh", "runtime.jar", "config.xml", "sheet.svg", "sheet.gif", "sheet.jpg",
            "sheet.webp.exe", "folder/sheet.webp", "sprites/sheet.png", "README.html", "notes.txt", "sheet%2f.png")) {
            archive("pet.json" to manifest, "spritesheet.webp" to sheet, path to sheet) { file ->
                rejected(path) { PetPackArchive.scan(file) }
            }
        }
    }

    @Test fun rejectsCaseInsensitiveSheetManifestAndNoteDuplicates() {
        for ((first, second) in listOf("spritesheet.webp" to "SPRITESHEET.WEBP", "pet.json" to "PET.JSON",
            "README.md" to "readme.MD")) archive(
            "Pack/pet.json" to manifest,
            *(if (first == "pet.json") emptyArray() else arrayOf("Pack/$first" to sheet)),
            "Pack/$second" to sheet
        ) { file -> rejected(second) { PetPackArchive.scan(file) } }
    }

    @Test fun rejectsAmbiguousManifestsAndCodexMixedWithShimejiXml() {
        for (path in listOf("Other/pet.json", "conf/actions.xml", "Other/conf/actions.xml", "conf/behaviors.xml")) {
            archive("pet.json" to manifest, "spritesheet.webp" to sheet, path to manifest) { file ->
                rejected(path) { PetPackArchive.scan(file) }
            }
        }
        archive("Pack/pet.json" to manifest, "Pack/spritesheet.webp" to sheet,
            "Pack/conf/actions.xml" to "<Shimeji/>".toByteArray()) { file -> rejected { PetPackArchive.scan(file) } }
    }

    @Test fun rejectsDeepWrapperAndResourcesOutsideTheChosenWrapper() {
        archive("a/b/pet.json" to manifest, "a/b/spritesheet.webp" to sheet) { file ->
            rejected { PetPackArchive.scan(file) }
        }
        for (outside in listOf("spritesheet.webp", "Other/sheet.png", "README.md")) archive(
            "Pack/pet.json" to manifest, "Pack/spritesheet.webp" to sheet, outside to sheet
        ) { file -> rejected(outside) { PetPackArchive.scan(file) } }
    }

    @Test fun rejectsUnexpectedDirectoriesPayloadsAndDirectoryFileCollisions() {
        for ((path, payload) in listOf("nested/" to byteArrayOf(), "sheet.png/" to byteArrayOf(), "Pack/" to sheet)) {
            archive("Pack/pet.json" to manifest, "Pack/spritesheet.webp" to sheet, path to payload) { file ->
                rejected(path) { PetPackArchive.scan(file) }
            }
        }
        archive("Pack/" to byteArrayOf(), "Pack/pet.json" to manifest, "pack" to sheet) { file ->
            rejected { PetPackArchive.scan(file) }
        }
    }

    @Test fun enforcesTheFourSheetLimit() {
        for (count in listOf(1, 4, 5)) archive(
            "pet.json" to manifest,
            *((0 until count).map { "sheet_$it.webp" to sheet }.toTypedArray())
        ) { file ->
            if (count <= 4) assertEquals(count, PetPackArchive.scan(file).images.size)
            else rejected { PetPackArchive.scan(file) }
        }
    }

    @Test fun boundsManifestBytesBeforeJsonParsingForRootAndWrapper() {
        for (root in listOf("", "Pack/")) {
            val atLimit = manifest + ByteArray(PetPackRules.MAX_MANIFEST_BYTES - manifest.size) { ' '.code.toByte() }
            archive(root + "pet.json" to atLimit, root + "spritesheet.webp" to sheet) { file ->
                assertEquals(PetPackRules.MAX_MANIFEST_BYTES, PetPackArchive.scan(file).manifest.size)
            }
            archive(root + "pet.json" to (atLimit + byteArrayOf(32)), root + "spritesheet.webp" to sheet) { file ->
                assertTrue(file.length() < 8192)
                rejected { PetPackArchive.scan(file) }
            }
        }
    }

    @Test fun boundsSheetAndNoteUncompressedSizes() {
        archive("pet.json" to manifest, "spritesheet.webp" to ByteArray(PetPackRules.MAX_FILE_BYTES)) { file ->
            assertEquals(PetPackRules.MAX_FILE_BYTES, PetPackArchive.scan(file).images.getValue("spritesheet.webp").size)
        }
        for ((path, size) in listOf("spritesheet.webp" to PetPackRules.MAX_FILE_BYTES + 1,
            "README.md" to PetPackRules.MAX_MANIFEST_BYTES + 1)) {
            archive("pet.json" to manifest, path to ByteArray(size)) { file ->
                assertTrue(file.length() < 8192)
                rejected(path) { PetPackArchive.scan(file) }
            }
        }
    }

    private fun archive(vararg entries: Pair<String, ByteArray>, block: (File) -> Unit) {
        val directory = Files.createTempDirectory("codex-archive-test").toFile()
        val file = File(directory, "source.zip")
        try {
            ZipOutputStream(file.outputStream()).use { zip -> entries.forEach { (name, bytes) ->
                zip.putNextEntry(ZipEntry(name)); zip.write(bytes); zip.closeEntry()
            } }
            block(file)
        } finally { file.delete(); directory.delete() }
    }

    private fun rejected(label: String = "invalid Codex archive", block: () -> Unit) {
        try { block(); fail("Accepted $label") } catch (_: IllegalArgumentException) { }
    }
}
