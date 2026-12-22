package com.longu.ll

import org.junit.Assert.*
import org.junit.Test

class PetFrameLayoutTest {
    @Test fun differentSizedCropsShareAnchorAndScaleWithoutClipping() {
        val sources = listOf(
            PetFrameLayout.Source(128, 128, PetFrameLayout.Anchor(64, 128)),
            PetFrameLayout.Source(48, 90, PetFrameLayout.Anchor(12, 80)),
            PetFrameLayout.Source(100, 40, PetFrameLayout.Anchor(-5, -10)))
        val canvas = PetFrameLayout.plan(sources)
        for (source in sources) {
            val placement = canvas.place(source)
            assertEquals(canvas.anchorX, placement.left + source.effectiveAnchor.x * canvas.scale, .001f)
            assertEquals(canvas.anchorY, placement.top + source.effectiveAnchor.y * canvas.scale, .001f)
            assertTrue(placement.left >= -.001f && placement.top >= -.001f)
            assertTrue(placement.left + placement.width <= 512.001f)
            assertTrue(placement.top + placement.height <= 512.001f)
        }
    }

    @Test fun defaultAnchorIsBottomCenterAndLargeFramesKeepCommonScale() {
        val small = PetFrameLayout.Source(96, 96)
        val large = PetFrameLayout.Source(1024, 2048)
        val canvas = PetFrameLayout.plan(listOf(small, large))
        assertEquals(PetFrameLayout.Anchor(48, 96), small.effectiveAnchor)
        assertEquals(256f, canvas.anchorX, 0f)
        assertEquals(512f, canvas.anchorY, 0f)
        assertEquals(24f, canvas.place(small).height, .001f)
        assertEquals(512f, canvas.place(large).height, .001f)
    }

    @Test fun runtimeMirrorKeepsAnchorStationary() {
        val source = PetFrameLayout.Source(80, 120, PetFrameLayout.Anchor(10, 110))
        val canvas = PetFrameLayout.plan(listOf(source))
        val placement = canvas.place(source)
        val sourceAnchor = placement.left + source.effectiveAnchor.x * canvas.scale
        assertEquals(sourceAnchor, canvas.size - sourceAnchor, .001f)
    }

    @Test fun wideFrameRestsOnLowerEdgeWithUnusedSpaceAbove() {
        val source = PetFrameLayout.Source(200, 40, PetFrameLayout.Anchor(100, 40))
        val canvas = PetFrameLayout.plan(listOf(source))
        val placement = canvas.place(source)
        assertEquals(512f, placement.top + placement.height, .001f)
        assertEquals(512f, canvas.anchorY, .001f)
        assertTrue(placement.top > 400f)
    }

    @Test fun rejectsEmptyExcessiveAndUnboundedGeometry() {
        val calls = listOf<() -> Any>(
            { PetFrameLayout.plan(emptyList()) },
            { PetFrameLayout.Source(0, 10) },
            { PetFrameLayout.Source(32769, 10) },
            { PetFrameLayout.Source(20, 20, PetFrameLayout.Anchor(Int.MIN_VALUE, 0)) },
            { PetFrameLayout.Source(20, 20, PetFrameLayout.Anchor(65537, 0)) },
            { PetFrameLayout.Source(20, 20, PetFrameLayout.Anchor(0, -65537)) },
            { PetFrameLayout.plan(List(257) { PetFrameLayout.Source(1, 1) }) },
            { PetFrameLayout.plan(listOf(PetFrameLayout.Source(1, 1)), 513) })
        for (call in calls) {
            try { call(); fail("Invalid geometry accepted") } catch (_: IllegalArgumentException) { }
        }
    }

    @Test fun internalDerivedAnchorBoundsStillProduceAnUnclippedCanvas() {
        val sources = listOf(
            PetFrameLayout.Source(32768, 10, PetFrameLayout.Anchor(65536, 10)),
            PetFrameLayout.Source(10, 10, PetFrameLayout.Anchor(-65536, -65536)))
        val canvas = PetFrameLayout.plan(sources)
        for (source in sources) {
            val placement = canvas.place(source)
            assertTrue(placement.left >= -.001f && placement.top >= -.001f)
            assertTrue(placement.left + placement.width <= 512.001f)
            assertTrue(placement.top + placement.height <= 512.001f)
        }
    }

    @Test fun samplingBoundsDecoderRoundingForNonPowerOfTwoDimensions() {
        assertEquals(1, PetFrameLayout.decodeSample(512, 512))
        assertEquals(2, PetFrameLayout.decodeSample(513, 1024))
        assertEquals(4, PetFrameLayout.decodeSample(1025, 512))
        assertEquals(64, PetFrameLayout.decodeSample(32768, 32768))
    }
}
