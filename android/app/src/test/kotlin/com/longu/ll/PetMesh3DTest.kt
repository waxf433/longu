package com.longu.ll

import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PetMesh3DTest {
    private fun drawing(name: String): PetTexture {
        // The direct runner starts at the repo root; Gradle can start in android/app.
        val asset = "assets/pets/dafeiyu/$name.png"
        val file = listOf(File(asset), File("../../$asset")).first { it.isFile }
        // Android's test compiler sees android.jar, not java.desktop. Resolve the
        // host JDK decoder only at JVM test runtime, and fail if a real PNG is missing.
        val read = Class.forName("javax.imageio.ImageIO").getMethod("read", File::class.java)
        val image = requireNotNull(read.invoke(null, file)) { "Unreadable texture: $asset" }
        val type = image.javaClass
        val width = type.getMethod("getWidth").invoke(image) as Int
        val height = type.getMethod("getHeight").invoke(image) as Int
        val int = Int::class.java
        val pixels = type.getMethod("getRGB", int, int, int, int, IntArray::class.java, int, int)
            .invoke(image, 0, 0, width, height, null, 0, width) as IntArray
        return PetTexture(width, height, pixels)
    }

    private val mesh by lazy { PetMesh3D(drawing("front"), drawing("side"), drawing("back")) }

    @Test fun concurrentViewsShareOnlySourceTexturesAndKeepSeparateRenderTargets() {
        val bank = PetTextureBank()
        val reads = mutableListOf<String>()
        fun open() = bank.newMesh { name -> reads += name; drawing(name) }
        val overlay = open()
        val preview = open()
        assertEquals(listOf("front", "side", "back"), reads)
        val pixels = overlay.render(128, "walk", 0.1, 0.5, 85.0)
        val snapshot = pixels.clone()
        val other = preview.render(128, "feed", 0.2, -1.0, 0.0)
        assertNotSame(pixels, other)
        assertArrayEquals(snapshot, pixels)
        assertFalse(snapshot.contentEquals(other))
        assertArrayEquals(snapshot, overlay.render(128, "walk", 0.1, 0.5, 85.0))
    }

    @Test fun nearerTrianglesWinInEitherOrderAndBackFacesAreCulled() {
        val raster = PetRaster3D()
        fun draw(depth: Float, color: Int, reversed: Boolean = false) {
            fun vertex(x: Float, y: Float) = PetRaster3D.Vertex().apply { set(x, y, depth, 0f, 0f, 1f) }
            val a = vertex(0f, 0f); val b = vertex(56f, 0f); val c = vertex(0f, 56f)
            val tex = PetTexture(1, 1, intArrayOf(color))
            if (reversed) raster.triangle(a, c, b, tex) else raster.triangle(a, b, c, tex)
        }
        for (nearFirst in listOf(false, true)) {
            raster.clear(64)
            if (nearFirst) draw(1.2f, 0xffff0000.toInt())
            draw(0.8f, 0xff00ff00.toInt())
            if (!nearFirst) draw(1.2f, 0xffff0000.toInt())
            draw(1.4f, 0xff0000ff.toInt(), reversed = true)
            assertEquals(0xffff0000.toInt(), raster.pixels[10 * 64 + 10])
            assertEquals(0, raster.pixels.last())
        }
        val pixels = raster.pixels
        raster.clear(64)
        assertSame(pixels, raster.pixels)
        assertTrue(pixels.all { it == 0 })
        draw(0.5f, 0xff00ff00.toInt())
        assertEquals(0xff00ff00.toInt(), pixels[10 * 64 + 10])
    }

    @Test fun bundledTexturesRenderDistinctViewsWithoutTouchingTheWindowEdges() {
        val views = mutableSetOf<Int>()
        for (angle in -180 until 180 step 15) {
            val pixels = mesh.render(128, "idle", 0.0, -1.0, angle.toDouble())
            views += pixels.contentHashCode()
            assertTrue("empty or flat at $angle", pixels.count { it != 0 } > pixels.size / 5)
            assertTrue("not textured at $angle", pixels.toSet().size > 256)
            for (i in 0..127) {
                assertEquals(0, pixels[i]); assertEquals(0, pixels[127 * 128 + i])
                assertEquals(0, pixels[i * 128]); assertEquals(0, pixels[i * 128 + 127])
            }
        }
        assertEquals(24, views.size)
        val a = mesh.render(128, "idle", 0.0, -1.0, 0.0).clone()
        assertArrayEquals(a, mesh.render(128, "idle", 0.0, -1.0, 360.0))
    }

    @Test fun turningDuringActionsKeepsTheSilhouetteInsideAllRenderSizes() {
        for (size in listOf(64, 128, 384)) {
            val previous = BooleanArray(size * size)
            for (action in listOf("pet", "play", "feed", "drag", "walk", "wallclimb")) {
                for (frame in 0..24) {
                    val angle = -180.0 + 15 * frame
                    val phase = if (action == "walk" || action == "wallclimb") (frame % 12) / 12.0 else -1.0
                    val pixels = mesh.render(size, action, frame * 0.045, phase, angle)
                    val context = "$action at $angle degrees, ${size}px"
                    var overlap = 0
                    var union = 0
                    var covered = 0
                    for (i in pixels.indices) {
                        val opaque = pixels[i] != 0
                        if (opaque) covered++
                        if (opaque && previous[i]) overlap++
                        if (opaque || previous[i]) union++
                        previous[i] = opaque
                    }
                    assertTrue("vanished: $context", covered > pixels.size / 5)
                    for (i in 0 until size) {
                        assertEquals(context, 0, pixels[i] or pixels[pixels.lastIndex - i] or
                            pixels[i * size] or pixels[(i + 1) * size - 1])
                    }
                    // Compare coverage rather than RGB: the visible texture legitimately
                    // changes at a seam, but a 15-degree turn must not detach the body.
                    if (frame > 0) assertTrue("discontinuous: $context", overlap * 4 >= union * 3)
                }
            }
        }
    }

    @Test fun walkingAndClimbingUsePhaseAndHoldingDoesNotResetTheArms() {
        for (angle in listOf(-85.0, 85.0)) {
            for (action in listOf("walk", "wallclimb")) {
                val first = mesh.render(160, action, 0.0, 0.25, angle).clone()
                val other = mesh.render(160, action, 0.0, 0.75, angle)
                assertTrue(first.indices.count { first[it] != other[it] } > 250)
                if (action == "wallclimb") {
                    assertArrayEquals(first, mesh.render(160, "wallgrip", 0.0, 0.25, angle))
                }
            }
        }
    }

    @Test fun interactionsMoveTheRigAndResizingClearsAllPreviousPixels() {
        val idle = mesh.render(128, "idle", 0.4, -1.0, 0.0).clone()
        for (action in listOf("pet", "play", "feed", "drag", "fly", "jump", "fall", "working", "celebrate")) {
            val pose = mesh.render(128, action, 0.4, -1.0, 0.0)
            assertTrue(action, idle.indices.count { idle[it] != pose[it] } > 100)
        }
        assertEquals(384 * 384, mesh.render(384, "play", 0.0, -1.0, 50.0).size)
        assertEquals(64 * 64, mesh.render(64, "jump", 0.0, -1.0, 0.0).size)
        assertArrayEquals(idle, mesh.render(128, "idle", 0.4, -1.0, 0.0))
    }

    @Test fun malformedTexturesAndInvalidRenderBudgetsAreRejected() {
        assertThrows(IllegalArgumentException::class.java) { PetTexture(16, 16, IntArray(255)) }
        assertThrows(IllegalArgumentException::class.java) { PetTexture(513, 1, IntArray(513)) }
        val raster = PetRaster3D()
        for (size in listOf(0, 63, 385, Int.MAX_VALUE)) {
            assertThrows(IllegalArgumentException::class.java) { raster.clear(size) }
        }
    }
}
