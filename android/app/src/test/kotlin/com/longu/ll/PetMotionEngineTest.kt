package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.abs
import kotlin.random.Random

class PetMotionEngineTest {
    private fun falling(seed: Int = 7) = PetMotionEngine(Random(seed)).apply {
        setBounds(2000f, 2000f)
        place(500f, 200f)
        release(700f, -300f)
    }

    @Test fun sameSecondAt15Through120HzHasSameTrajectory() {
        val reference = falling().apply { repeat(120) { advance(1.0 / 120) } }
        for (rate in listOf(15, 30, 60, 90, 120)) {
            val pet = falling().apply { repeat(rate) { advance(1.0 / rate) } }
            assertEquals("x at $rate Hz", reference.x, pet.x, 0.001f)
            assertEquals("y at $rate Hz", reference.y, pet.y, 0.001f)
            assertEquals(reference.vx, pet.vx, 0.001f)
            assertEquals(reference.vy, pet.vy, 0.001f)
        }
    }

    @Test fun seededDecisionsAndPhysicsAreDeterministicAtDifferentRates() {
        fun simulate(rate: Int) = PetMotionEngine(Random(31)).apply {
            setBounds(800f, 650f); place(400f, 650f)
            repeat(rate * 20) { advance(1.0 / rate) }
        }
        val low = simulate(15)
        val high = simulate(120)
        assertEquals(high.x, low.x, 0.001f)
        assertEquals(high.y, low.y, 0.001f)
        assertEquals(high.mode, low.mode)
    }

    @Test fun rawThrowIsGentleAndAirDragDissipatesSpeed() {
        val pet = falling()
        assertEquals(196f, pet.vx, 0.001f)
        val speed = abs(pet.vx)
        repeat(60) { pet.advance(1.0 / 120) }
        assertTrue(abs(pet.vx) < speed * 0.8f)
        assertTrue(pet.vy > 0f)
    }

    @Test fun cancelDoesNotThrowAndPauseDoesNotChangeState() {
        val pet = falling()
        pet.release(1200f, -1200f, cancelled = true)
        assertEquals(0f, pet.vx, 0f)
        assertEquals(0f, pet.vy, 0f)
        val x = pet.x; val y = pet.y
        repeat(200) { pet.pause() }
        assertEquals(x, pet.x, 0f); assertEquals(y, pet.y, 0f)
        pet.advance(1.0 / 120)
        assertTrue(pet.y - y < 0.2f)
    }

    @Test fun landingHasOneDampedBounceSquashesAndSettles() {
        val pet = PetMotionEngine(Random(1)).apply {
            setBounds(600f, 400f); place(200f, 250f); release(0f, 200f)
        }
        var bounces = 0
        var previousVy = pet.vy
        var sawSquash = false
        repeat(180) {
            pet.advance(1.0 / 120)
            if (previousVy > 0f && pet.vy < 0f) bounces++
            if (pet.squash > 0.02f) sawSquash = true
            previousVy = pet.vy
        }
        assertEquals(1, bounces)
        assertTrue(sawSquash)
        assertTrue(pet.grounded)
        assertEquals(0f, pet.vy, 0f)
        assertEquals(0f, pet.squash, 0f)
    }

    @Test fun wallReflectsOnlyIncomingVelocityAndLosesEnergy() {
        val pet = PetMotionEngine(Random(1)).apply {
            setBounds(300f, 2000f); place(299f, 100f); release(1000f, 0f)
        }
        val initial = pet.vx
        pet.advance(1.0 / 120)
        assertTrue(pet.vx < 0f)
        assertTrue(abs(pet.vx) < initial * 0.4f)
        val reflected = pet.vx
        pet.advance(1.0 / 120)
        assertTrue(pet.vx < 0f)
        assertTrue(abs(pet.vx) <= abs(reflected))
        assertEquals(1f, pet.facing, 0f)
    }

    @Test fun zeroAndNegativeBoundsStayFiniteAndNeverJitter() {
        val pet = PetMotionEngine(Random(2)).apply {
            setBounds(-1f, 0f); place(100f, 100f); release(1000f, 1000f)
        }
        repeat(1200) { pet.advance(1.0 / 120) }
        assertEquals(0f, pet.x, 0f); assertEquals(0f, pet.y, 0f)
        assertEquals(0f, pet.vx, 0f); assertEquals(0f, pet.vy, 0f)
    }

    @Test fun longStallIsCappedAndAirborneDecisionsNeverResetJump() {
        val stalled = falling().apply { advance(30.0) }
        val short = falling().apply { advance(0.1) }
        assertEquals(short.x, stalled.x, 0f)
        assertEquals(short.y, stalled.y, 0f)
        val pet = PetMotionEngine(Random(8)).apply {
            setBounds(1000f, 100000f); place(500f, 100f); release(0f, 0f)
        }
        repeat(600) { pet.advance(1.0 / 120) }
        assertTrue(pet.vy > 3000f)
        assertFalse(pet.grounded)
    }

    @Test fun idleClockCanWakeBehaviorWithoutPhysicsFrames() {
        var woke = false
        for (seed in 0..20) {
            val pet = PetMotionEngine(Random(seed)).apply { setBounds(500f, 500f); place(200f, 500f) }
            assertTrue(pet.resting)
            repeat(4) { pet.wakeResting(0.5) }
            if (!pet.resting) woke = true
        }
        assertTrue(woke)
    }

    @Test fun walkingAcceleratesAndFlightSteersWithoutVelocitySnaps() {
        var testedWalk = false
        var testedFly = false
        for (seed in 0..100) {
            val pet = PetMotionEngine(Random(seed)).apply {
                setBounds(1000f, 800f); place(500f, 800f)
                repeat(3) { wakeResting(0.5) }
            }
            if (pet.mode == "walk") {
                assertEquals(0f, pet.vx, 0f)
                pet.advance(1.0 / 120)
                assertTrue(abs(pet.vx) in 0.1f..2f)
                repeat(60) { pet.advance(1.0 / 120) }
                assertEquals(38f, abs(pet.vx), 0.01f)
                testedWalk = true
            }
            if (pet.mode == "fly") {
                assertEquals(0f, pet.vy, 0f)
                pet.advance(1.0 / 120)
                assertTrue(pet.vy in -4f..-0.1f)
                assertTrue(abs(pet.vx) < 3f)
                assertFalse(pet.grounded)
                testedFly = true
            }
        }
        assertTrue(testedWalk)
        assertTrue(testedFly)
    }

    @Test fun expandingBoundsWakesGravityForPreviouslyRestingPet() {
        val pet = PetMotionEngine(Random(5)).apply {
            setBounds(500f, 500f); place(200f, 500f)
        }
        assertTrue(pet.resting)
        pet.setBounds(600f, 800f)
        assertFalse(pet.grounded)
        assertFalse(pet.resting)
        pet.advance(1.0 / 60)
        assertTrue(pet.y > 500f)
        assertTrue(pet.vy > 0f)
    }

    @Test fun shimejiClimbAttachesToEdgeAndStopsAtScreenEnd() {
        var climber: PetMotionEngine? = null
        for (seed in 0..200) {
            val candidate = PetMotionEngine(Random(seed)).apply {
                setBounds(500f, 800f)
                place(200f, 800f)
                repeat(8) { wakeResting(0.5) }
            }
            if (candidate.mode == "climb") {
                climber = candidate
                break
            }
        }
        assertNotNull(climber)
        val pet = climber!!
        assertTrue(pet.x == 0f || pet.x == 500f)
        val initialY = pet.y
        pet.advance(0.1)
        assertEquals("climb", pet.mode)
        assertTrue(pet.y < initialY)
        // One integration of dy/dt, with exponential acceleration from 0 toward -34 dp/s.
        val expectedY = initialY - 34f * (0.1f - (1f - kotlin.math.exp(-0.4f)) / 4f)
        assertEquals(expectedY, pet.y, 0.03f)
        val edge = pet.x
        repeat(600) { pet.advance(1.0 / 120) }
        assertEquals(edge, pet.x, 0f)
        assertTrue(pet.y in 0f..800f)
    }

    @Test fun flightTargetIsNearLaunchHeightRatherThanUninitializedScreenTop() {
        var tested = false
        for (seed in 0..100) {
            val pet = PetMotionEngine(Random(seed)).apply {
                setBounds(1000f, 800f); place(500f, 800f)
                repeat(3) { wakeResting(0.5) }
            }
            if (pet.mode != "fly") continue
            repeat(120) { pet.advance(1.0 / 120) }
            assertTrue("Flight should steer toward launch height minus 120 dp", pet.y in 650f..780f)
            assertEquals("fly", pet.mode)
            tested = true
        }
        assertTrue(tested)
    }
}
