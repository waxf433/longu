package com.longu.ll

import kotlin.math.abs
import kotlin.random.Random
import org.junit.Assert.*
import org.junit.Test

/** Drive the display callback, fixed-step integration and actual frame selector together. */
class PetGaitPlaybackTest {
    private val walk = List(19) { if (it % 3 == 2) 90 else 80 }
    private val wall = List(6) { 115 }
    private val tracks = mapOf(
        "idle" to listOf(200), "walk" to walk, "wallclimb" to wall,
        "wallgrip" to wall.take(1), "climb" to listOf(1000), "pet" to listOf(90, 130),
    )

    private fun expectedFrame(track: List<Int>, phase: Double): Int {
        var remaining = phase * track.sum()
        for ((index, duration) in track.withIndex()) {
            if (remaining < duration) return index
            remaining -= duration
        }
        error("Out-of-range phase $phase")
    }

    private fun PetAnimationClock.sample(pet: PetMotionEngine, now: Long): String {
        val action = PetSpriteTransform.attachmentAction(pet.mode, true, pet.ascendingWall, pet.pullingUpWall)
            ?: if (pet.walkingStride) "walk" else pet.mode
        setFacing(PetSpriteTransform.facingForAction(pet.facing, action) < 0f)
        select(action, now, PetSpriteTransform.gaitForAction(action, true, pet))
        return action
    }

    private fun walking(width: Float, floor: Float, seed: Int) = PetMotionEngine(Random(seed),
        PetMotionEngine.Config(0, 1, 0, 0, 0, dwellScale = 10.0)).apply {
        setBounds(width, floor); place(width / 2, floor)
        repeat(15) { wakeResting(1.0) }
    }

    @Test fun irregularVsyncWalksOntoEitherWallThenSwitchesToTimedCeiling() {
        val walls = mutableSetOf<Float>()
        val gaps = longArrayOf(8, 8, 9, 25, 8, 33, 16, 8, 50, 9, 17)
        for (seed in 0..5) {
            val pet = walking(120f, 92f, seed)
            val pacer = PetFramePacer().apply { configure(50) }
            val clock = PetAnimationClock().apply { load(tracks, 0L) }
            var now = 0L
            val changes = mutableListOf<String>()
            val steps = mutableSetOf<Int>()
            for (i in 0..650) {
                now += gaps[i % gaps.size]
                val dt = pacer.frame(now * 1_000_000) ?: continue
                pet.advance(dt)
                val pose = clock.sample(pet, now)
                if (pose != changes.lastOrNull()) changes += pose
                if (pose == "climb") {
                    assertEquals("ceiling", pet.mode)
                    assertEquals(180.0, PetSpriteTransform.meshYaw(pose, pet), 0.0)
                    assertEquals(1000L, clock.delay(now))
                    break
                }
                val onWall = pose == "wallclimb"
                if (onWall) {
                    walls += pet.x
                    assertEquals(pet.x == 0f, clock.facingLeft)
                    assertEquals(if (pet.x == 0f) -85.0 else 85.0, PetSpriteTransform.meshYaw(pose, pet), 0.0)
                } else steps += clock.index
                val phase = if (onWall) (92f - pet.y) / 28.0 else abs(pet.x - 60f) / 67.2
                assertEquals(expectedFrame(if (onWall) wall else walk, phase % 1.0), clock.index)
                assertNull(clock.delay(now))
                assertFalse(clock.tick(now + 20000))
            }
            assertTrue(steps.size > 10)
            assertEquals(listOf("walk", "wallclimb", "climb"), changes)
        }
        assertEquals(setOf(0f, 120f), walls)
    }

    @Test fun screenOffAndAStallDoNotReplaySkippedFramesOrOldDecodes() {
        val pet = walking(900f, 400f, 3)
        val pacer = PetFramePacer()
        val clock = PetAnimationClock().apply { load(tracks, 0) }
        fun frame(ms: Long) {
            val dt = pacer.frame(ms * 1_000_000) ?: return
            pet.advance(dt)
            clock.sample(pet, ms)
        }
        for (i in 0L..55L) frame(i * 17)
        val x = pet.x; val index = clock.index
        val old = clock.beginDecode()!!
        clock.setPaused(true, 940); pet.pause(); pacer.reset()
        assertNull(clock.beginDecode())
        clock.setPaused(false, 30000); frame(30000)
        assertEquals(x, pet.x, 0f)
        assertEquals(index, clock.index)
        assertFalse(clock.finishDecode(old))
        val current = clock.beginDecode()!!
        frame(45000)
        assertTrue(abs(pet.x - x) in 2f..6.5f)
        val expected = expectedFrame(walk, (abs(pet.x - 450f) / 67.2) % 1.0)
        repeat(20) { frame(45000) }
        assertEquals(expected, clock.index)
        assertTrue(clock.finishDecode(current))
        assertNull(clock.delay(45000))
        assertTrue(clock.select("pet", 45000, PetSpriteTransform.gaitForAction("pet", true, pet)))
        assertEquals(90L, clock.delay(45000))
        clock.sample(pet, 45200)
        assertEquals(expected, clock.index)
        assertTrue(clock.select("walk", 45300, PetSpriteTransform.gaitForAction("walk", false, pet)))
        assertEquals(80L, clock.delay(45300))
    }

    @Test fun disablingMovementDuringDescentShowsIdleWithoutLosingTheFall() {
        val pet = PetMotionEngine(Random(4)).apply {
            setBounds(300f, 500f); place(110f, 200f); release(0f, 100f); advance(0.1)
        }
        val frames = PetAnimationClock().apply { load(tracks + ("fall" to listOf(85, 95)), 0) }
        val mesh = PetPoseClock3D(smoothTurns = true)
        fun show(paused: Boolean, now: Long) {
            val action = PetSpriteTransform.priorityAction(
                dragging = false, interaction = null, paused = paused, attachment = null,
                falling = pet.vy > 1f && pet.y < 500f,
            ) ?: pet.mode
            frames.select(action, now)
            mesh.select(action, PetSpriteTransform.meshYaw(action, pet), -1.0)
            mesh.sample(now)
        }
        show(false, 0)
        assertEquals("fall", frames.action)
        val y = pet.y
        pet.pause()
        show(true, 100)
        assertEquals("idle", frames.action)
        assertEquals("idle", mesh.action)
        assertEquals(160L, mesh.frameInterval(prompt = false, still = false))
        show(false, 60000)
        assertEquals(y, pet.y, 0f)
        assertEquals("fall", mesh.action)
        assertEquals(85L, frames.delay(60000))
    }

    @Test fun pausingAutonomousMovementStillAllowsManualInteractionAndDragging() {
        fun choose(dragging: Boolean, interaction: String?, paused: Boolean) = PetSpriteTransform.priorityAction(
            dragging, interaction, paused, attachment = "climb", falling = true,
        )
        assertEquals("drag", choose(true, "feed", true))
        assertEquals("feed", choose(false, "feed", true))
        assertEquals("climb", choose(false, null, false))
        assertEquals("idle", choose(false, null, true))
        assertNull(PetSpriteTransform.priorityAction(false, null, false, null, false))
    }

    @Test fun holdingDoesNotDiscardAnOutstandingPullOrStartATimer() {
        val clock = PetAnimationClock().apply { load(tracks, 0) }
        clock.select("wallclimb", 10, 0.6)
        val token = clock.beginDecode()!!
        assertFalse(clock.select("wallgrip", 12, 0.6))
        assertTrue(clock.finishDecode(token))
        assertNull(clock.delay(10000))
        assertEquals(3, clock.index)
        assertFalse(clock.select("wallclimb", 10000, 0.61))
        assertTrue(clock.select("wallgrip", 10010)) // No phase: keep the legacy timed track.
        assertEquals(115L, clock.delay(10010))
    }

    @Test fun reducedMotionPreviewOnlyDrawsOnDemandAndCoalescesCameraChanges() {
        val preview = PetPoseClock3D(smoothTurns = false)
        assertEquals(45L, preview.frameInterval(prompt = true, still = true))
        preview.sample(0)
        assertNull(preview.frameInterval(prompt = false, still = true))
        // Multiple slider events while the worker is rendering need just the final pose.
        preview.select("idle", -20.0, -1.0)
        preview.select("idle", -75.0, -1.0)
        assertEquals(45L, preview.frameInterval(prompt = false, still = true))
        preview.sample(45)
        assertEquals(-75.0, preview.yaw, 0.0)
        assertNull(preview.frameInterval(prompt = false, still = true))
        assertEquals(160L, preview.frameInterval(prompt = false, still = false))
    }

    @Test fun renderingKeepsClimbTimeAndPausesMidTurnWithoutReplayingWallTime() {
        val clock = PetPoseClock3D(smoothTurns = true)
        clock.select("wallclimb", 85.0, 0.3)
        clock.sample(0)
        assertFalse(clock.select("wallclimb", 85.0, 0.4))
        clock.sample(100)
        clock.select("wallgrip", 85.0, 0.4)
        clock.sample(150)
        assertEquals(0.15, clock.seconds, 1e-9)
        assertEquals(0.4, clock.phase, 0.0)
        clock.select("wallclimb", 85.0, 0.42)
        clock.sample(200)
        assertEquals(0.2, clock.seconds, 1e-9)
        clock.select("climb", 180.0, -1.0)
        clock.sample(250)
        assertEquals(106.0, clock.yaw, 0.0)
        assertEquals(0.0, clock.seconds, 0.0)
        clock.pause(); clock.sample(60000)
        assertEquals(106.0, clock.yaw, 0.0)
        assertEquals(0.0, clock.seconds, 0.0)
        clock.sample(120000)
        assertEquals(0.18, clock.seconds, 0.0)
        assertEquals(180.0, clock.yaw, 0.0)
        clock.select("climb", -180.0, -1.0)
        clock.sample(120050)
        assertEquals(-180.0, clock.yaw, 0.0)
        assertTrue(clock.select("climb", -180.0, -1.0, restart = true))
        clock.sample(120095)
        assertEquals(0.0, clock.seconds, 0.0)
    }

    @Test fun wallGripRetainsANonzeroFrameAndResumesOnTheSameStride() {
        for (seed in 0..20) {
            fun attached() = PetMotionEngine(Random(seed)).apply {
                setBounds(300f, 2000f); place(0f, 1800f); release(0f, 0f)
                assertTrue(attachToNearbyEdge())
            }
            val pet = attached()
            val reference = attached()
            var steps = 0L
            var pulled = 0.0
            val clock = PetAnimationClock().apply { load(tracks, 0) }
            val pacer = PetFramePacer()
            var held = -1.0
            for (frame in 0..1350) {
                val nanos = frame * 1_000_000_000L / 90
                val dt = pacer.frame(nanos) ?: continue
                pet.advance(dt)
                if (!pet.ascendingWall) break
                // A display interval can straddle the grip-to-pull boundary. Count only
                // the active substeps of an independent 240 Hz run, not residual grip drift.
                val targetSteps = frame * 240L / 90
                while (steps < targetSteps) {
                    val y = reference.y
                    reference.advance(1.0 / 240)
                    if (reference.pullingUpWall) pulled += y - reference.y
                    steps++
                }
                assertEquals(reference.y, pet.y, 0f)
                val phase = (pulled / 28.0) % 1.0
                assertEquals(phase, pet.gaitPhase, 0.00001)
                val now = nanos / 1_000_000
                val pose = clock.sample(pet, now)
                if (pose == "wallgrip") {
                    if (expectedFrame(wall, pet.gaitPhase) == 0) continue
                    if (held < 0) held = pet.gaitPhase
                    assertEquals(held, pet.gaitPhase, 0.0)
                    assertEquals(expectedFrame(wall, held), clock.index)
                    assertNull(clock.delay(now))
                } else if (held >= 0) {
                    assertEquals(expectedFrame(wall, phase), clock.index)
                    return
                }
            }
        }
        fail("No grip and restart observed")
    }
}
