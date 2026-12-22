package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import java.io.File

class PetPackPreviewPlanTest {
    @Test fun preservesFrameOrderDurationAndFirstUseImageIndexes() {
        val plan = PetPackPreviewPlan.build(listOf(
            PetPackPreviewPlan.Frame("b", 17), PetPackPreviewPlan.Frame("a", 60000),
            PetPackPreviewPlan.Frame("b", 1), PetPackPreviewPlan.Frame("c", 33)))
        assertEquals(listOf("b", "a", "c"), plan.imageKeys)
        assertEquals(listOf(0, 1, 0, 2), plan.frames.map { it.image })
        assertEquals(listOf(17, 60000, 1, 33), plan.frames.map { it.durationMs })
        assertEquals(4, plan.totalFrames)
        assertFalse(plan.truncated)
    }

    @Test fun truncatesFramesRatherThanDistinctImagesAndKeepsExactPrefix() {
        val frames = (0 until 256).map { PetPackPreviewPlan.Frame("image-${it % 3}", it + 1) }
        val plan = PetPackPreviewPlan.build(frames)
        assertEquals(64, plan.frames.size)
        assertEquals(listOf("image-0", "image-1", "image-2"), plan.imageKeys)
        assertEquals((1..64).toList(), plan.frames.map { it.durationMs })
        assertEquals((0 until 64).map { it % 3 }, plan.frames.map { it.image })
        assertEquals(256, plan.totalFrames)
        assertTrue(plan.truncated)
    }

    @Test fun imageAndDecodedOutputBoundsHoldAtFrameLimit() {
        for (count in listOf(1, 63, 64, 65, 256)) {
            val plan = PetPackPreviewPlan.build((0 until count).map { PetPackPreviewPlan.Frame("image-$it", 100) })
            assertEquals(minOf(count, 64), plan.imageKeys.size)
            assertEquals(minOf(count, 64), plan.frames.size)
            assertEquals(count, plan.totalFrames)
            assertEquals(count > 64, plan.truncated)
            assertTrue(plan.imageKeys.size * PetPackPreviewPlan.IMAGE_BUDGET_BYTES <= PetPackPreviewPlan.MAX_TOTAL_BYTES)
            assertTrue(PetPackPreviewPlan.IMAGE_BUDGET_BYTES <= PetPackPreviewPlan.MAX_IMAGE_BYTES)
            assertTrue(plan.imageKeys.size * PetPackPreviewPlan.MAX_SIDE * PetPackPreviewPlan.MAX_SIDE * 4 <= 64 * 96 * 96 * 4)
        }
    }

    @Test fun snapshotsInputAndOnlyIndexesTheSelectedPrefix() {
        val source = mutableListOf(PetPackPreviewPlan.Frame("first", 100))
        val plan = PetPackPreviewPlan.build(source)
        source[0] = PetPackPreviewPlan.Frame("replacement", 200)
        assertEquals(listOf("first"), plan.imageKeys)
        assertEquals(100, plan.frames.single().durationMs)
        val prefix = List(64) { PetPackPreviewPlan.Frame("same", 17) }
        val bounded = PetPackPreviewPlan.build(prefix + PetPackPreviewPlan.Frame("", -1))
        assertEquals(listOf("same"), bounded.imageKeys)
        assertTrue(bounded.truncated)
    }

    @Test fun onlyAllowedMissingActionsFallBackToIdle() {
        for (action in PetPackRules.actions) {
            assertEquals("idle", PetPackPreviewPlan.action(action, setOf("idle")))
            assertEquals(action, PetPackPreviewPlan.action(action, setOf("idle", action)))
        }
        for (action in listOf("", "../idle", "unknown", "IDLE")) rejected {
            PetPackPreviewPlan.action(action, setOf("idle", action))
        }
        rejected { PetPackPreviewPlan.action("walk", setOf("jump")) }
    }

    @Test fun rejectsInvalidSelectedFrames() {
        rejected { PetPackPreviewPlan.build(emptyList()) }
        for (duration in listOf(Int.MIN_VALUE, -1, 0, 60001, Int.MAX_VALUE)) rejected {
            PetPackPreviewPlan.build(listOf(PetPackPreviewPlan.Frame("image", duration)))
        }
        rejected { PetPackPreviewPlan.build(listOf(PetPackPreviewPlan.Frame("", 17))) }
    }

    @Test fun sampleArchiveHasStableBoundedPreviewPlans() {
        val sample = System.getProperty("pet.shimeji.sample") ?: return
        val parsed = PetPackShimeji.parse(PetPackArchive.scan(File(sample)))
        for (action in PetPackRules.actions) {
            val selected = PetPackPreviewPlan.action(action, parsed.animations.keys)
            val frames = parsed.animations.getValue(selected)
            for (left in listOf(false, true)) {
                val input = frames.map { PetPackPreviewPlan.Frame(if (left) it.path else it.rightPath ?: it.path, it.durationMs) }
                val plan = PetPackPreviewPlan.build(input)
                assertEquals(frames.size, plan.totalFrames)
                assertEquals(input.take(64), plan.frames.map { PetPackPreviewPlan.Frame(plan.imageKeys[it.image], it.durationMs) })
                assertTrue(plan.imageKeys.size <= 64)
                assertEquals(frames.size > 64, plan.truncated)
            }
        }
    }

    private fun rejected(block: () -> Unit) {
        try { block(); fail("Expected rejection") } catch (_: IllegalArgumentException) { }
    }
}
