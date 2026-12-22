package com.longu.ll

import org.junit.Assert.*
import org.junit.Test

class PetDirectionalFramesTest {
    private fun frame(anchor: PetFrameLayout.Anchor? = null, right: String? = "img/right.png") =
        PetPackShimeji.Frame("img/left.png", 100, anchor, right)

    @Test fun distinctRightImageUsesReflectedLeftAnchorAndExplicitMirrorFlags() {
        val result = PetDirectionalFrames.plan(mapOf("idle" to listOf(frame(PetFrameLayout.Anchor(12, 70))))) {
            if (it == "img/left.png") 80 to 90 else 140 to 120
        }
        val pair = result.animations.getValue("idle").single()
        assertEquals(PetFrameLayout.Source(140, 120, PetFrameLayout.Anchor(128, 70)), pair.right.source)
        assertEquals("img/right.png", pair.right.path)
        assertFalse(pair.right.mirror)
        assertEquals(PetFrameLayout.Source(80, 90, PetFrameLayout.Anchor(12, 70)), pair.left!!.source)
        assertEquals("img/left.png", pair.left.path)
        assertTrue(pair.left.mirror)
        assertEquals(listOf(pair.right, pair.left), result.variants)
    }

    @Test fun missingAnchorDerivesFromOriginalLeftDimensionsIncludingOddWidth() {
        val result = PetDirectionalFrames.plan(mapOf("idle" to listOf(frame()))) {
            if (it == "img/left.png") 81 to 95 else 140 to 120
        }
        val pair = result.animations.getValue("idle").single()
        assertNull(pair.left!!.source.anchor)
        assertEquals(PetFrameLayout.Anchor(40, 95), pair.left.source.effectiveAnchor)
        assertEquals(PetFrameLayout.Anchor(100, 95), pair.right.source.anchor)
    }

    @Test fun negativeAndOutsideAnchorsPreserveSharedContactPointWithoutClippingEitherFacing() {
        val anchors = listOf(PetFrameLayout.Anchor(-12, -30), PetFrameLayout.Anchor(200, 300),
            PetFrameLayout.Anchor(-32768, 32768), PetFrameLayout.Anchor(32768, -32768))
        val result = PetDirectionalFrames.plan(mapOf("idle" to anchors.map { frame(it) })) {
            if (it == "img/left.png") 80 to 90 else 32768 to 120
        }
        val canvas = result.layout
        assertEquals(65536, result.animations.getValue("idle")[2].right.source.effectiveAnchor.x)
        result.animations.getValue("idle").zip(anchors).forEach { (pair, anchor) ->
            assertEquals(PetFrameLayout.Anchor(32768 - anchor.x, anchor.y), pair.right.source.effectiveAnchor)
        }
        for (variant in result.variants) {
            val placement = canvas.place(variant.source)
            val anchor = variant.source.effectiveAnchor
            val anchorX = placement.left + anchor.x * canvas.scale
            assertEquals(canvas.anchorX, if (variant.mirror) canvas.size - anchorX else anchorX, .001f)
            assertEquals(canvas.anchorY, placement.top + anchor.y * canvas.scale, .001f)
            assertTrue(placement.left >= -.001f && placement.top >= -.001f)
            assertTrue(placement.left + placement.width <= 512.001f)
            assertTrue(placement.top + placement.height <= 512.001f)
        }
    }

    @Test fun differentRightDimensionsParticipateInOneCommonScale() {
        val result = PetDirectionalFrames.plan(mapOf("idle" to listOf(frame()))) {
            if (it == "img/left.png") 100 to 100 else 1000 to 2000
        }
        val pair = result.animations.getValue("idle").single()
        assertEquals(.256f, result.layout.scale, .00001f)
        assertEquals(512f, result.layout.place(pair.right.source).height, .001f)
        assertEquals(25.6f, result.layout.place(pair.left!!.source).height, .001f)
        for (variant in result.variants) {
            val placement = result.layout.place(variant.source)
            assertTrue(placement.left >= -.001f && placement.top >= -.001f)
            assertTrue(placement.left + placement.width <= 512.001f)
            assertTrue(placement.top + placement.height <= 512.001f)
        }
    }

    @Test fun noRightImageKeepsOldMirroredBaselineAndSharedLayoutExactly() {
        val frames = listOf(frame(right = null), frame(PetFrameLayout.Anchor(-12, 70), null))
        val result = PetDirectionalFrames.plan(mapOf("idle" to frames, "walk" to frames)) { 81 to 95 }
        assertEquals(2, result.variants.size)
        val oldSources = frames.map { PetFrameLayout.Source(81, 95, it.anchor) }
        assertEquals(PetFrameLayout.plan(oldSources), result.layout)
        assertEquals(oldSources, result.animations.getValue("idle").map { it.right.source })
        assertTrue(result.animations.values.flatten().all { it.right.mirror && it.left == null })
        assertEquals(result.animations.getValue("idle"), result.animations.getValue("walk"))
    }

    @Test fun deduplicationIncludesPathSourceAndMirrorButCachesDimensionsByPath() {
        val calls = mutableListOf<String>()
        val sameImage = PetPackShimeji.Frame("img/same.png", 100, PetFrameLayout.Anchor(50, 100), "img/same.png")
        val result = PetDirectionalFrames.plan(mapOf("idle" to listOf(sameImage, sameImage.copy(durationMs = 200),
            sameImage.copy(anchor = PetFrameLayout.Anchor(51, 100)), sameImage.copy(path = "img/other.png")))) {
            calls.add(it)
            100 to 100
        }
        val pair = result.animations.getValue("idle").first()
        assertEquals(pair.right.source, pair.left!!.source)
        assertNotEquals(pair.right, pair.left)
        assertEquals(5, result.variants.size)
        assertEquals(listOf("img/same.png", "img/other.png"), calls)
    }

    @Test fun rejects257DistinctVariantsEvenWhenTheyShareOneImage() {
        val frames = (0..127).map { PetPackShimeji.Frame("img/same.png", 100, PetFrameLayout.Anchor(it, 256), "img/same.png") }
        assertEquals(256, PetDirectionalFrames.plan(mapOf("idle" to frames)) { 256 to 256 }.variants.size)
        rejected { PetDirectionalFrames.plan(mapOf("idle" to frames +
            PetPackShimeji.Frame("img/same.png", 100, PetFrameLayout.Anchor(128, 256)))) { 256 to 256 } }
    }

    @Test fun missingLeftOrRightImagesAndInvalidDimensionsFailDuringPlanning() {
        for (missing in listOf("img/left.png", "img/right.png")) rejected {
            PetDirectionalFrames.plan(mapOf("idle" to listOf(frame()))) {
                require(it != missing) { "Missing image: $it" }
                100 to 100
            }
        }
        rejected { PetDirectionalFrames.plan(mapOf("idle" to listOf(frame()))) { 0 to 100 } }
        rejected { PetDirectionalFrames.plan(mapOf("idle" to listOf(frame()))) { 100 to 32769 } }
        rejected { PetDirectionalFrames.plan(emptyMap()) { 100 to 100 } }
    }

    private fun rejected(block: () -> Unit) {
        try { block(); fail("Invalid directional frame plan accepted") } catch (_: IllegalArgumentException) { }
    }
}
