package com.longu.ll

import org.junit.Assert.*
import org.junit.Test

class PetPackCodexTest {
    private fun manifest(version: Any? = 2, path: Any? = "spritesheet.webp") = mapOf(
        "id" to "deepseek-whale-v2", "displayName" to "蓝色大肥鱼桌宠 V2.0.6",
        "description" to "会翻词典、会哼歌，还会偷吃你留到下午的点心。",
        "spriteVersionNumber" to version, "spritesheetPath" to path
    )

    @Test fun validatesThePinnedUpstreamManifestAsStructuralValues() {
        val result = PetPackCodex.validateManifest(manifest())
        assertEquals(2, result.spriteVersionNumber)
        assertEquals("spritesheet.webp", result.spritesheetPath)
        assertEquals("deepseek-whale-v2", result.id)
        assertEquals("蓝色大肥鱼桌宠 V2.0.6", result.displayName)
        assertTrue(requireNotNull(result.description).contains("翻词典"))
        for (version in listOf<Number>(2, 2L, 2.0, 2.0f)) {
            assertEquals(2, PetPackCodex.validateManifest(manifest(version)).spriteVersionNumber)
        }
        val minimal = PetPackCodex.validateManifest(mapOf("spriteVersionNumber" to 2, "spritesheetPath" to "sheet.png"))
        assertNull(minimal.id)
        assertNull(minimal.displayName)
        assertNull(minimal.description)
    }

    @Test fun allowsOnlySafePngOrWebpFilenames() {
        for (path in listOf("spritesheet.webp", "spritesheet-web.webp", "sheet.png", "Sheet_2.PNG")) {
            assertEquals(path, PetPackCodex.validateManifest(manifest(path = path)).spritesheetPath)
        }
        for (path in listOf("", "../sheet.webp", "/sheet.webp", "//sheet.webp", "C:/sheet.webp", "folder/sheet.webp",
            "folder\\sheet.webp", "./sheet.webp", "sheet.webp.exe", "sheet.jpg", "sheet.gif", "sheet.svg",
            "https://example.org/sheet.webp", "sheet.webp?x=1", "sheet%2f.webp", "sheet\n.webp", "sheet\u0000.webp",
            ".hidden.webp", "sheet..webp", "sheet.webp ", "a".repeat(121) + ".webp")) {
            rejected { PetPackCodex.validateManifest(manifest(path = path)) }
        }
        for (path in listOf(null, 2, listOf("sheet.webp"), mapOf("file" to "sheet.webp"))) {
            rejected { PetPackCodex.validateManifest(manifest(path = path)) }
        }
    }

    @Test fun rejectsUnsupportedOrNonNumericVersionsAndMissingStructuralFields() {
        for (version in listOf(null, "2", true, 1, 3, 2.1, -2, Double.NaN, Double.POSITIVE_INFINITY, Long.MAX_VALUE)) {
            rejected { PetPackCodex.validateManifest(manifest(version)) }
        }
        rejected { PetPackCodex.validateManifest(manifest() - "spriteVersionNumber") }
        rejected { PetPackCodex.validateManifest(manifest() - "spritesheetPath") }
    }

    @Test fun manifestWhitelistRejectsBehaviorFieldsAndMalformedMetadata() {
        for (key in listOf("animations", "frames", "script", "url", "spriteversionnumber", "formatVersion")) {
            rejected { PetPackCodex.validateManifest(manifest() + (key to "ignored()")) }
        }
        for ((key, maxLength) in listOf("id" to 120, "displayName" to 80, "description" to 500)) {
            for (value in listOf(null, 1, emptyMap<String, String>(), "", " ", "x\u0000y", "x\ny", "x\u007fy", "x".repeat(maxLength + 1))) {
                rejected { PetPackCodex.validateManifest(manifest() + (key to value)) }
            }
            assertNotNull(PetPackCodex.validateManifest(manifest() + (key to "x".repeat(maxLength))))
        }
    }

    @Test fun nineAndElevenRowsProduceIdenticalVisualPlansWithoutPaddingRows() {
        val web = PetPackCodex.plan(1536, 1872)
        val desktop = PetPackCodex.plan(1536, 2288)
        assertEquals(web, desktop)
        assertEquals(mapOf("idle" to 6, "walk" to 8, "jump" to 5, "pet" to 4, "play" to 6),
            web.animations.mapValues { it.value.size })
        val rects = web.animations.values.flatten().flatMap { listOfNotNull(it.right, it.left) }
        assertEquals(37, rects.size)
        assertEquals(37, rects.toSet().size)
        assertTrue(rects.all { it.y < 9 * 208 })
        assertEquals(setOf(0, 1, 2, 3, 4, 8), rects.map { it.y / 208 }.toSet())
    }

    @Test fun allCropsStayWithinContentCellsAndSheetBounds() {
        for (height in listOf(1872, 2288)) {
            for (frame in PetPackCodex.plan(1536, height).animations.values.flatten()) {
                assertEquals(100, frame.durationMs)
                for (rect in listOfNotNull(frame.right, frame.left)) {
                    assertEquals(192, rect.width)
                    assertEquals(192, rect.height)
                    assertEquals(0, rect.x % 192)
                    assertEquals(16, rect.y % 208)
                    assertTrue(rect.x >= 0 && rect.x + rect.width <= 1536)
                    assertTrue(rect.y >= 16 && rect.y + rect.height <= height)
                }
            }
        }
        val plan = PetPackCodex.plan(1536, 1872)
        assertEquals(PetPackCodex.SourceRect(0, 16, 192, 192), plan.animations.getValue("idle").first().right)
        assertEquals(PetPackCodex.SourceRect(960, 1680, 192, 192), plan.animations.getValue("play").last().right)
    }

    @Test fun walkPairsMatchingRightAndAlreadyLeftFacingRowsWithoutChangingTheirCoordinates() {
        val plan = PetPackCodex.plan(1536, 1872)
        for ((index, frame) in plan.animations.getValue("walk").withIndex()) {
            assertEquals(PetPackCodex.SourceRect(index * 192, 224, 192, 192), frame.right)
            assertEquals(PetPackCodex.SourceRect(index * 192, 432, 192, 192), frame.left)
        }
        assertEquals(1536, plan.animations.getValue("walk").last().right.let { it.x + it.width })
        assertTrue(plan.animations.filterKeys { it != "walk" }.values.flatten().all { it.left == null })
    }

    @Test fun unsupportedActionsRemainAbsentForExistingIdleFallbackAndWarningsExplainCompatibility() {
        val result = PetPackCodex.plan(1536, 1872)
        assertEquals(setOf("idle", "walk", "jump", "pet", "play"), result.animations.keys)
        for (action in listOf("feed", "fall", "fly", "climb", "drag", "sorry", "think", "dictionary")) {
            assertFalse(result.animations.containsKey(action))
        }
        assertEquals(640, result.animations.getValue("pet").first().right.y)
        assertEquals(848, result.animations.getValue("jump").first().right.y)
        assertTrue(result.warnings.any { it.contains("100ms") && it.contains("兼容策略") && it.contains("不复现") })
        assertTrue(result.warnings.any { it.contains("回退 idle") })
        assertTrue(result.warnings.any { it.contains("左向") && it.contains("预镜像") })
    }

    @Test fun rejectsAnyUnverifiedDimensionsBeforeBuildingCrops() {
        for ((width, height) in listOf(0 to 0, -1536 to 1872, 1536 to -1872, 1535 to 1872, 1537 to 1872,
            1536 to 1871, 1536 to 1873, 1536 to 2080, 1536 to 2287, 1536 to 2289, 768 to 936,
            3072 to 3744, Int.MAX_VALUE to Int.MAX_VALUE)) {
            rejected { PetPackCodex.plan(width, height) }
        }
    }

    private fun rejected(block: () -> Unit) {
        try { block(); fail("Unsafe or unsupported Codex input accepted") } catch (_: IllegalArgumentException) { }
    }
}
