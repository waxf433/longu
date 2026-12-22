package com.longu.ll

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class PetPackDafeiyuTest {
    private val front = byteArrayOf(1, 2)
    private val side = byteArrayOf(3, 4)
    private val back = byteArrayOf(5, 6)

    @Test fun importsChinesePathsAsBoundedDragonboneData() = archive(*views()) { file ->
        val result = PetPackArchive.scan(file)
        assertEquals("dragonbone", result.format)
        assertEquals("大肥鱼三视图", result.sourceName)
        assertEquals(setOf("sprites/front.png", "sprites/side.png", "sprites/back.png"), result.images.keys)
        assertArrayEquals(front, result.images["sprites/front.png"])
        assertArrayEquals(side, result.images["sprites/side.png"])
        assertArrayEquals(back, result.images["sprites/back.png"])
        assertEquals(setOf("sprites/side.png"), result.mirrorPaths)
        assertTrue(result.warnings.any { it == "三视图素材包，原生模拟运动，不运行Python" })
        PetPackRules.validateManifestStructure(result.manifest)
        val json = result.manifest.toString(Charsets.UTF_8)
        assertTrue(json.contains("\"name\":\"大肥鱼三视图\""))
        assertFalse(json.contains("\"author\""))
        assertFalse(json.contains("\"license\""))
        val mappings = mapOf("idle" to "front", "walk" to "side", "climb" to "back",
            "fall" to "front", "drag" to "front", "jump" to "front")
        mappings.forEach { (action, view) ->
            assertTrue(json.contains("\"$action\":[{\"file\":\"sprites/$view.png\",\"durationMs\":200}]"))
        }
        assertEquals(mappings.size, Regex("durationMs").findAll(json).count())
        assertTrue(result.images.size < PetPackRules.MAX_IMAGES)
    }

    @Test fun acceptsOneChineseWrapperAndBoundedNotesWithoutUsingRootAsMetadata() {
        val root = "大肥鱼\"三视图/"
        archive(*(views(root) + arrayOf(root to byteArrayOf(), (root + "sprites/") to byteArrayOf(),
            (root + "README.md") to "原创测试说明".toByteArray(), (root + "LICENSE") to "CC0 test".toByteArray(),
            (root + "sprites/icon.png") to byteArrayOf(9)))) { file ->
            val result = PetPackArchive.scan(file)
            assertEquals(3, result.images.size)
            assertFalse(result.manifest.toString(Charsets.UTF_8).contains("大肥鱼\\\"三视图"))
        }
    }

    @Test fun originalResolutionWinsOverCompleteNumericVariants() {
        val entries = views() + views(suffix = "_187", payload = byteArrayOf(7)) +
            views(suffix = "_238", payload = byteArrayOf(8)) + views(suffix = "_306", payload = byteArrayOf(9))
        archive(*entries) { file -> assertArrayEquals(front, PetPackArchive.scan(file).images["sprites/front.png"]) }
    }

    @Test fun acceptsAnyCompletePositiveIntegerSuffixAndSelectsLargestWithoutOverflow() {
        val huge = "9".repeat(60)
        val entries = views(suffix = "_99", payload = byteArrayOf(7)) +
            views(suffix = "_238", payload = byteArrayOf(8)) + views(suffix = "_$huge", payload = byteArrayOf(9))
        archive(*entries) { file -> assertArrayEquals(byteArrayOf(9), PetPackArchive.scan(file).images["sprites/front.png"]) }
    }

    @Test fun rejectsMissingViewsAndIncompleteAdditionalSizeSets() {
        archive(*views().dropLast(1).toTypedArray()) { file -> rejected { PetPackArchive.scan(file) } }
        archive(*(views() + ("sprites/正面_238.png" to front))) { file -> rejected { PetPackArchive.scan(file) } }
        archive(*arrayOf("sprites/正面_187.png" to front, "sprites/侧面_238.png" to side,
            "sprites/背面_306.png" to back)) { file -> rejected { PetPackArchive.scan(file) } }
    }

    @Test fun rejectsAmbiguousRootsNestedRootsAndDuplicateCase() {
        listOf(views() + views("extra/"), views("one/") + views("two/"), views("one/two/"),
            views() + ("sprites/正面.PNG" to front), views() + ("sprites/" to byteArrayOf()) + ("SPRITES/" to byteArrayOf()))
            .forEach { entries -> archive(*entries) { file -> rejected { PetPackArchive.scan(file) } } }
    }

    @Test fun acceptsCaseInsensitivePngExtension() {
        archive(*views().map { it.first.removeSuffix("png") + "PNG" to it.second }.toTypedArray()) { file ->
            assertEquals(3, PetPackArchive.scan(file).images.size)
        }
    }

    @Test fun rejectsSourceRepositoryAndEveryUnexpectedResource() {
        listOf("桌宠.py", "requirements.txt", ".gitignore", "run.bat", "sprites/extra.png", "sprites/正面.jpg",
            "sprites/正面_0.png", "sprites/正面_0238.png", "sprites/正面_-1.png", "sprites/正面_2.5.png",
            "README.py", "conf/config.json", "sprites/evil.png.exe", "other/README.md", "extra/").forEach { path ->
            archive(*(views() + (path to byteArrayOf()))) { file -> rejected(path) { PetPackArchive.scan(file) } }
        }
    }

    @Test fun notesMustStayInsideSelectedRoot() = archive(
        *(views("fish/") + ("README.md" to byteArrayOf()))) { file -> rejected { PetPackArchive.scan(file) } }

    @Test fun pathRulesAndLimitsApplyBeforeAdapting() {
        listOf("../sprites/正面.png", "x/../sprites/正面.png", "sprites\\正面.png", "sprites/\u0000.png",
            "x".repeat(241) + "/README.md").forEach { path ->
            archive(*(views() + (path to front))) { file -> rejected { PetPackArchive.scan(file) } }
        }
        val root = "中".repeat(230) + "/"
        archive(*views(root)) { file -> rejected { PetPackArchive.scan(file) } }
    }

    @Test fun countIncludesDirectoriesAndUnusedSizeVariants() {
        val images = (1..22).flatMap { views(suffix = "_$it").toList() }.toTypedArray()
        archive(*images) { file -> rejected { PetPackArchive.scan(file) } }
        val directories = (1..94).map { "dir$it/" to byteArrayOf() }.toTypedArray()
        archive(*(views() + directories)) { file -> rejected { PetPackArchive.scan(file) } }
    }

    @Test fun appliesNoteImageAndAggregateByteLimitsEvenToUnusedVariants() {
        archive(*(views() + ("README.md" to ByteArray(PetPackRules.MAX_MANIFEST_BYTES + 1)))) { file ->
            rejected { PetPackArchive.scan(file) }
        }
        val large = ByteArray(PetPackRules.MAX_FILE_BYTES)
        archive(*(views() + views(suffix = "_238", payload = ByteArray(PetPackRules.MAX_FILE_BYTES + 1)))) { file ->
            rejected { PetPackArchive.scan(file) }
        }
        val entries = (1..5).flatMap { views(suffix = "_$it", payload = large).toList() }.toTypedArray()
        archive(*entries) { file -> rejected { PetPackArchive.scan(file) } }
    }

    @Test fun rejectsDirectoryDataAndFileDirectoryCollision() {
        archive(*(views() + ("sprites/" to byteArrayOf(1)))) { file -> rejected { PetPackArchive.scan(file) } }
        archive(*(views() + ("sprites/正面.png/" to byteArrayOf()))) { file -> rejected { PetPackArchive.scan(file) } }
    }

    @Test fun existingJsonKeepsItsOriginalRulesAndDoesNotAcquireAdapterWarnings() {
        val manifest = "{\"formatVersion\":1}".toByteArray()
        archive(*arrayOf("pet.json" to manifest, *views())) { file ->
            val result = PetPackArchive.scan(file)
            assertArrayEquals(manifest, result.manifest)
            assertTrue(result.warnings.isEmpty())
            assertTrue(result.mirrorPaths.isEmpty())
        }
        archive(*arrayOf("pet.json" to manifest, *views(), "README.md" to byteArrayOf())) { file ->
            rejected { PetPackArchive.scan(file) }
        }
        val many = (1..94).map { "d$it/" to byteArrayOf() }.toTypedArray()
        archive(*arrayOf("pet.json" to manifest, *views(), *many)) { file -> rejected { PetPackArchive.scan(file) } }
    }

    @Test fun existingXmlOrUnsupportedManifestNeverFallsBackToThreeViews() {
        listOf("conf/actions.xml", "actions.xml", "root/conf/actions.xml", "nested/pet.json", "PET.JSON",
            "deep/root/conf/actions.xml", "other/ACTIONS.XML").forEach { path ->
            archive(*(views() + (path to "invalid existing manifest".toByteArray()))) { file ->
                rejected(path) { PetPackArchive.scan(file) }
            }
        }
    }

    @Test fun conversionRequiresExactlySelectedImages() {
        val layout = PetPackDafeiyu.detect(views().map { it.first })
        rejected { PetPackDafeiyu.convert(layout, mapOf(layout.front to front)) }
        rejected { PetPackDafeiyu.convert(layout, views().toMap() + ("extra.png" to front)) }
    }

    private fun views(root: String = "", suffix: String = "", payload: ByteArray? = null) = arrayOf(
        (root + "sprites/正面$suffix.png") to (payload ?: front),
        (root + "sprites/侧面$suffix.png") to (payload ?: side),
        (root + "sprites/背面$suffix.png") to (payload ?: back))

    private fun archive(vararg entries: Pair<String, ByteArray>, block: (File) -> Unit) {
        val directory = Files.createTempDirectory("dafeiyu-pack-test").toFile()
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

    private fun rejected(label: String = "invalid pack", block: () -> Unit) {
        try { block(); throw AssertionError("Accepted $label") }
        catch (_: IllegalArgumentException) { }
    }
}
