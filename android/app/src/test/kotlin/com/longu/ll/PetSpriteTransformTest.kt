package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.max
import kotlin.math.min

class PetSpriteTransformTest {
    private fun range(size: Float, pivot: Float, scale: Float): Pair<Float, Float> {
        val a = pivot * (1f - scale)
        val b = pivot + (size - pivot) * scale
        return min(a, b) to max(a, b)
    }

    @Test fun oldZeroHorizontalPivotReproducesFullyClippedLeftTurn() {
        val old = range(240f, 0f, -1f)
        assertEquals(-240f, old.first, 0f)
        assertEquals(0f, old.second, 0f)
    }

    @Test fun bothDirectionsKeepEveryPixelInsideWindowBeforeAndAfterResize() {
        for (width in listOf(1, 48, 80, 127, 128, 240, 512)) {
            for (height in listOf(48, 80, 127, 384)) {
                for (facing in listOf(-1f, 1f)) {
                    for (squash in listOf(0f, 0.15f, 0.5f)) {
                        val value = PetSpriteTransform.of(width, height, facing, squash)
                        val horizontal = range(width.toFloat(), value.pivotX, value.scaleX)
                        val vertical = range(height.toFloat(), value.pivotY, value.scaleY)
                        assertEquals(0f, horizontal.first, 0.0001f)
                        assertEquals(width.toFloat(), horizontal.second, 0.0001f)
                        assertTrue(vertical.first >= 0f)
                        assertEquals(height.toFloat(), vertical.second, 0.0001f)
                    }
                }
            }
        }
    }

    @Test fun narrowPortraitArtworkStaysInSameVisibleRegionWhenFacingChanges() {
        val width = 80f
        val artworkWidth = width * 200f / 306f
        val inset = (width - artworkWidth) / 2f
        for (facing in listOf(-1f, 1f)) {
            val value = PetSpriteTransform.of(80, 80, facing, 0f)
            fun map(x: Float) = value.pivotX + (x - value.pivotX) * value.scaleX
            assertEquals(inset, min(map(inset), map(width - inset)), 0.0001f)
            assertEquals(width - inset, max(map(inset), map(width - inset)), 0.0001f)
        }
    }

    @Test fun interactionShrinkAndInvalidInputsDoNotMoveArtOutsideWindow() {
        for (facing in listOf(-1f, 1f)) {
            val value = PetSpriteTransform.of(80, 80, facing, 0f)
            val horizontal = range(80f, value.pivotX, value.scaleX * 0.86f)
            val vertical = range(80f, value.pivotY, 0.86f)
            assertTrue(horizontal.first > 0f && horizontal.second < 80f)
            assertTrue(vertical.first > 0f && vertical.second == 80f)
        }
        val value = PetSpriteTransform.of(-1, 0, Float.NaN, Float.NaN)
        assertEquals(PetSpriteTransform.Value(0f, 0f, 1f, 1f), value)
    }

    @Test fun onlyOptedInAscendingWallUsesAnimatedClimbOrStationaryGrip() {
        assertEquals("wallclimb", PetSpriteTransform.attachmentAction("climb", true, true, true))
        assertEquals("wallgrip", PetSpriteTransform.attachmentAction("climb", true, true, false))
        assertEquals("climb", PetSpriteTransform.attachmentAction("climb", true, false, true))
        assertEquals("climb", PetSpriteTransform.attachmentAction("climb", false, true, true))
        assertEquals("climb", PetSpriteTransform.attachmentAction("ceiling", true, false, false))
        for (mode in listOf("idle", "walk", "jump", "fall", "fly", "drag")) {
            assertNull(PetSpriteTransform.attachmentAction(mode, true, true, true))
        }
    }

    @Test fun onlyDedicatedWallArtFacesItsAttachedEdge() {
        for (legacyFacing in listOf(-1f, 1f)) {
            for (action in listOf("wallclimb", "wallgrip")) {
                assertEquals(-legacyFacing, PetSpriteTransform.facingForAction(legacyFacing, action), 0f)
            }
            for (action in listOf("climb", "fall", "idle", "walk", "drag", "play")) {
                assertEquals(legacyFacing, PetSpriteTransform.facingForAction(legacyFacing, action), 0f)
            }
        }
    }
}
