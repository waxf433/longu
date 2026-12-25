package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.abs
import kotlin.random.Random

class PetMotionEngineTest {
    private fun only(behavior: String, speed: Float = 1f, dwell: Double = 1.0) = PetMotionEngine.Config(
        idleWeight = if (behavior == "idle") 1 else 0,
        walkWeight = if (behavior == "walk") 1 else 0,
        jumpWeight = if (behavior == "jump") 1 else 0,
        climbWeight = if (behavior == "climb") 1 else 0,
        flyWeight = if (behavior == "fly") 1 else 0,
        speedScale = speed,
        dwellScale = dwell,
    )

    private fun falling(seed: Int = 7) = PetMotionEngine(Random(seed)).apply {
        setBounds(2000f, 2000f)
        place(500f, 200f)
        release(700f, -300f)
    }

    @Test fun oneDeadlineReplacesPollingAndPausingCannotLaunchAMove() {
        val pet = PetMotionEngine(Random(9), only("walk", dwell = 5.0)).apply {
            setBounds(1000f, 700f); place(500f, 700f)
        }
        pet.wakeResting(2.0, allowDecision = false)
        assertTrue(pet.resting)
        assertEquals(5.0, pet.secondsUntilDecision, 1e-9)
        pet.pause()
        pet.wakeResting(5.0, allowDecision = false)
        assertTrue(pet.resting)
        assertEquals(0.0, pet.secondsUntilDecision, 0.0)
        pet.wakeResting(0.001)
        assertEquals("walk", pet.mode)
        assertEquals(500f, pet.x, 0f)
    }

    @Test fun lateWakeChoosesOnlyOnceAndNeverIntegratesMissedMovement() {
        fun wake(seconds: Double) = PetMotionEngine(Random(2), only("fly", dwell = 3.0)).apply {
            setBounds(1000f, 700f); place(500f, 700f)
            wakeResting(seconds)
            advance(0.05)
        }
        val exact = wake(4.2)
        val stalled = wake(600.0)
        assertEquals("fly", stalled.mode)
        assertEquals(exact.secondsUntilDecision, stalled.secondsUntilDecision, 1e-9)
        assertEquals(exact.y, stalled.y, 0f)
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

    @Test fun walkCycleUsesTravelNotFrameCountAndRespectsBodySize() {
        fun walking(hz: Int, size: Float) = PetMotionEngine(Random(3), only("walk")).apply {
            setBounds(1000f, 400f, size); place(500f, 400f)
            repeat(3) { wakeResting(0.5) }
            repeat(hz) { advance(1.0 / hz) }
        }
        for (size in listOf(48f, 80f, 128f)) {
            val reference = walking(120, size)
            assertEquals("walk", reference.mode)
            val expected = (abs(reference.x - 500f) / (size * 0.84)) % 1.0
            assertEquals(expected, reference.gaitPhase, 0.00001)
            for (hz in listOf(15, 30, 60, 90)) {
                val pet = walking(hz, size)
                assertEquals(reference.gaitPhase, pet.gaitPhase, 0.00001)
                assertEquals(reference.x, pet.x, 0.001f)
            }
        }
    }

    @Test fun wallCycleTracksOnlyUphillTravelAndNeverCountsRelocation() {
        for (left in listOf(true, false)) {
            val pet = PetMotionEngine(Random(8)).apply {
                setBounds(300f, 600f, 80f)
                place(if (left) 4f else 296f, 320f); release(0f, 0f)
                assertTrue(attachToNearbyEdge())
            }
            assertEquals(0.0, pet.gaitPhase, 0.0)
            repeat(120) { pet.advance(1.0 / 120) }
            assertTrue(pet.pullingUpWall)
            assertEquals(((320f - pet.y) / 28.0) % 1.0, pet.gaitPhase, 0.00001)
            val phase = pet.gaitPhase
            pet.pause(); pet.setBounds(600f, 600f, 100f)
            assertEquals(phase, pet.gaitPhase, 0.0)
            val startY = pet.y
            pet.advance(0.05)
            assertEquals((phase + (startY - pet.y) / 35.0) % 1.0, pet.gaitPhase, 0.00001)
            pet.play()
            assertEquals(0.0, pet.gaitPhase, 0.0)
            pet.advance(0.1)
            assertEquals(0.0, pet.gaitPhase, 0.0)
            pet.place(100f, 200f); pet.release(800f, -200f); pet.advance(0.1)
            assertEquals(0.0, pet.gaitPhase, 0.0)
        }
    }

    @Test fun strideResetsAtWallAndCeilingWithoutChangingTheMotionPath() {
        fun pet(size: Float) = PetMotionEngine(Random(7), only("climb", dwell = 10.0)).apply {
            setBounds(100f, 90f, size); place(50f, 90f)
            repeat(15) { wakeResting(1.0) }
        }
        val a = pet(48f); val b = pet(128f)
        var reachedWall = false
        repeat(240 * 10) {
            val previous = a.mode
            a.advance(1.0 / 240); b.advance(1.0 / 240)
            assertEquals(a.x, b.x, 0f); assertEquals(a.y, b.y, 0f)
            assertEquals(a.mode, b.mode)
            assertTrue(a.gaitPhase >= 0.0 && a.gaitPhase < 1.0)
            if (previous == "walk" && a.mode == "climb") {
                reachedWall = true
                assertEquals(0.0, a.gaitPhase, 0.0)
            }
            if (a.mode == "ceiling") {
                assertTrue(reachedWall)
                assertEquals(0.0, a.gaitPhase, 0.0)
                return
            }
        }
        fail("Expected a continuous walk, climb and ceiling transition")
    }

    @Test fun brakingCompletesTheWalkButDraggingAndGroundThrowsDoNotStep() {
        val pet = PetMotionEngine(Random(31), PetMotionEngine.Config(
            idleWeight = 1, walkWeight = 1, jumpWeight = 0, climbWeight = 0, flyWeight = 0,
        )).apply { setBounds(20000f, 800f); place(10000f, 800f) }
        var braking = false
        repeat(240 * 120) {
            val phase = pet.gaitPhase
            val x = pet.x
            pet.advance(1.0 / 240)
            if (pet.mode == "idle" && abs(pet.vx) >= 0.5f) {
                assertTrue(pet.walkingStride)
                assertEquals((phase + abs(pet.x - x) / 67.2) % 1.0, pet.gaitPhase, 0.00001)
                braking = true
            } else if (braking && pet.resting) {
                assertFalse(pet.walkingStride)
                assertEquals(0.0, pet.gaitPhase, 0.0)
                pet.place(300f, 800f); pet.release(800f, 0f); pet.advance(0.1)
                assertTrue(pet.x > 300f)
                assertFalse(pet.walkingStride)
                assertEquals(0.0, pet.gaitPhase, 0.0)
                return
            }
        }
        fail("Expected to see a walk decelerate to rest")
    }

    @Test fun wallGripHoldsPhaseOnlyAfterDecelerationAndResumesWithoutReplay() {
        for (seed in 0..20) {
            val pet = PetMotionEngine(Random(seed)).apply {
                setBounds(300f, 2000f); place(0f, 1800f); release(0f, 0f)
                assertTrue(attachToNearbyEdge())
            }
            var held = false
            repeat(240 * 15) {
                val phase = pet.gaitPhase
                val y = pet.y
                pet.advance(1.0 / 240)
                if (pet.ascendingWall) {
                    if (!pet.pullingUpWall) {
                        assertTrue(abs(pet.vy) <= 1f)
                        assertEquals(phase, pet.gaitPhase, 0.0)
                        held = true
                    } else {
                        assertEquals((phase + (y - pet.y) / 28.0) % 1.0, pet.gaitPhase, 0.00001)
                        if (held) return
                    }
                }
            }
        }
        fail("Expected to see a grip followed by a new pull")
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

    @Test fun dragPlacementNearEitherWallAttachesAndClimbsAfterRelease() {
        for (left in listOf(true, false)) {
            val pet = PetMotionEngine(Random(7)).apply {
                setBounds(300f, 400f)
                place(if (left) 16f else 284f, 200f)
                release(if (left) -100f else 100f, 100f)
            }
            assertTrue(pet.attachToNearbyEdge())
            assertEquals("climb", pet.mode)
            assertTrue(pet.ascendingWall)
            assertTrue(pet.pullingUpWall)
            assertEquals(if (left) 0f else 300f, pet.x, 0f)
            assertEquals(200f, pet.y, 0f)
            assertEquals(0f, pet.vx, 0f)
            assertEquals(0f, pet.vy, 0f)
            assertFalse(pet.grounded)
            assertTrue(pet.secondsUntilDecision in 2.0..5.0)
            repeat(60) { pet.advance(1.0 / 120) }
            assertEquals("climb", pet.mode)
            assertEquals(if (left) 0f else 300f, pet.x, 0f)
            assertTrue(pet.y < 195f)
        }
    }

    @Test fun dragPlacementNearTopAttachesAndCrawlsOrHangs() {
        var sawTravel = false
        for (seed in 0..12) {
            val pet = PetMotionEngine(Random(seed)).apply {
                setBounds(300f, 400f); place(150f, 16f); release(100f, -100f)
            }
            assertTrue(pet.attachToNearbyEdge())
            assertEquals("ceiling", pet.mode)
            assertFalse(pet.ascendingWall)
            assertFalse(pet.pullingUpWall)
            assertEquals(150f, pet.x, 0f)
            assertEquals(0f, pet.y, 0f)
            assertEquals(0f, pet.vx, 0f)
            assertEquals(0f, pet.vy, 0f)
            assertTrue(pet.secondsUntilDecision in 2.0..5.0)
            repeat(120) { pet.advance(1.0 / 120) }
            assertEquals("ceiling", pet.mode)
            assertEquals(0f, pet.y, 0f)
            assertFalse(pet.grounded)
            if (abs(pet.x - 150f) > 1f) sawTravel = true
        }
        assertTrue(sawTravel)
    }

    @Test fun topHasPriorityAtBothCornersAndNearestSideWinsOnNarrowScreens() {
        for (x in listOf(8f, 292f)) {
            val pet = PetMotionEngine(Random(8)).apply {
                setBounds(300f, 400f); place(x, 8f); release(0f, 0f)
            }
            assertTrue(pet.attachToNearbyEdge())
            assertEquals("ceiling", pet.mode)
            assertEquals(x, pet.x, 0f)
            assertEquals(0f, pet.y, 0f)
        }
        for (x in listOf(8f, 12f)) {
            val pet = PetMotionEngine(Random(8)).apply {
                setBounds(20f, 400f); place(x, 200f); release(0f, 0f)
            }
            assertTrue(pet.attachToNearbyEdge())
            assertEquals(if (x < 10f) 0f else 20f, pet.x, 0f)
        }
    }

    @Test fun attachmentRequiresProximityAndNeverUsesTheFloor() {
        for ((x, y) in listOf(16.01f to 200f, 283.99f to 200f, 150f to 16.01f, 150f to 400f)) {
            val pet = PetMotionEngine(Random(8)).apply {
                setBounds(300f, 400f); place(x, y); release(100f, 50f)
            }
            val mode = pet.mode; val vx = pet.vx; val vy = pet.vy
            assertFalse(pet.attachToNearbyEdge())
            assertEquals(x, pet.x, 0f); assertEquals(y, pet.y, 0f)
            assertEquals(mode, pet.mode)
            assertEquals(vx, pet.vx, 0f); assertEquals(vy, pet.vy, 0f)
        }
        val pet = PetMotionEngine(Random(8)).apply {
            setBounds(300f, 400f); place(24f, 200f); release(0f, 0f)
        }
        assertTrue(pet.attachToNearbyEdge(24f))
        assertEquals(0f, pet.x, 0f)
    }

    @Test fun strongThrowAwayFromAnEdgeIsPreservedButThrowTowardItAttaches() {
        for ((x, y, rawVx, rawVy) in listOf(
            listOf(8f, 200f, 1000f, 0f),
            listOf(292f, 200f, -1000f, 0f),
            listOf(150f, 8f, 0f, 1000f),
        )) {
            val pet = PetMotionEngine(Random(8)).apply {
                setBounds(300f, 400f); place(x, y); release(rawVx, rawVy)
            }
            val vx = pet.vx; val vy = pet.vy
            assertFalse(pet.attachToNearbyEdge())
            assertEquals("jump", pet.mode)
            assertEquals(vx, pet.vx, 0f); assertEquals(vy, pet.vy, 0f)
            pet.release(-rawVx, -rawVy)
            assertTrue(pet.attachToNearbyEdge())
            assertEquals(0f, pet.vx, 0f); assertEquals(0f, pet.vy, 0f)
        }
    }

    @Test fun nearbyAttachmentSurvivesResizeAndRejectsDegenerateOrInvalidInputs() {
        for ((x, y) in listOf(8f to 200f, 292f to 200f, 150f to 8f)) {
            val pet = PetMotionEngine(Random(8)).apply {
                setBounds(300f, 400f); place(x, y); release(0f, 0f)
            }
            for (distance in listOf(Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, -1f)) {
                assertFalse(pet.attachToNearbyEdge(distance))
                assertEquals(x, pet.x, 0f); assertEquals(y, pet.y, 0f)
            }
            assertTrue(pet.attachToNearbyEdge())
            val mode = pet.mode
            pet.setBounds(500f, 600f)
            assertEquals(mode, pet.mode)
            if (mode == "climb") assertEquals(if (x < 150f) 0f else 500f, pet.x, 0f)
            else assertEquals(0f, pet.y, 0f)
            repeat(60) { pet.advance(1.0 / 120) }
            assertEquals(mode, pet.mode)
            pet.setBounds(0f, 0f)
            assertFalse(pet.attachToNearbyEdge())
            assertTrue(pet.resting)
        }
        for ((width, height) in listOf(0f to 400f, 300f to 0f, Float.NaN to Float.POSITIVE_INFINITY)) {
            val pet = PetMotionEngine(Random(8)).apply {
                setBounds(width, height); place(Float.NaN, Float.NEGATIVE_INFINITY); release(0f, 0f)
            }
            assertFalse(pet.attachToNearbyEdge())
            pet.advance(0.1)
            assertTrue(pet.x.isFinite() && pet.y.isFinite() && pet.vx.isFinite() && pet.vy.isFinite())
        }
    }

    @Test fun ordinaryWalkingReachesEitherWallThenClimbsWithoutTeleporting() {
        val walls = mutableSetOf<Float>()
        for (seed in 0..20) {
            val pet = PetMotionEngine(Random(seed), only("walk", dwell = 10.0)).apply {
                setBounds(80f, 400f); place(40f, 400f)
                repeat(15) { wakeResting(1.0) }
            }
            assertEquals("walk", pet.mode)
            var steps = 0
            while (pet.mode == "walk" && steps++ < 120 * 5) {
                val x = pet.x; val y = pet.y
                pet.advance(1.0 / 120)
                assertTrue(abs(pet.x - x) < 1f)
                assertTrue(abs(pet.y - y) < 1f)
            }
            assertEquals("climb", pet.mode)
            walls += pet.x
            val y = pet.y
            repeat(60) { pet.advance(1.0 / 120) }
            assertEquals("climb", pet.mode)
            assertTrue(pet.y < y)
        }
        assertEquals(setOf(0f, 80f), walls)
    }

    @Test fun dragEdgeAttachmentsMatchAcrossDisplayRates() {
        for ((x, y) in listOf(8f to 200f, 292f to 200f, 150f to 8f)) {
            fun simulate(rate: Int) = PetMotionEngine(Random(31)).apply {
                setBounds(300f, 400f); place(x, y); release(0f, 0f)
                assertTrue(attachToNearbyEdge())
                repeat(rate * 20) { advance(1.0 / rate) }
            }
            val expected = simulate(120)
            for (rate in listOf(15, 30, 60, 90)) {
                val actual = simulate(rate)
                assertEquals(expected.mode, actual.mode)
                assertEquals(expected.x, actual.x, 0.001f)
                assertEquals(expected.y, actual.y, 0.001f)
                assertEquals(expected.vx, actual.vx, 0.001f)
                assertEquals(expected.vy, actual.vy, 0.001f)
                assertEquals(expected.secondsUntilDecision, actual.secondsUntilDecision, 0.00001)
            }
        }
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
        val walkSpeeds = mutableSetOf<Int>()
        for (seed in 0..30) {
            val walk = PetMotionEngine(Random(seed), only("walk")).apply {
                setBounds(1000f, 800f); place(500f, 800f); repeat(3) { wakeResting(0.5) }
            }
            assertEquals("walk", walk.mode)
            assertEquals(0f, walk.vx, 0f)
            walk.advance(1.0 / 120)
            assertTrue(abs(walk.vx) in 0.1f..2f)
            repeat(60) { walk.advance(1.0 / 120) }
            assertTrue(abs(walk.vx) in 24f..64f)
            walkSpeeds += abs(walk.vx).toInt()

            val fly = PetMotionEngine(Random(seed), only("fly")).apply {
                setBounds(1000f, 800f); place(500f, 800f); repeat(3) { wakeResting(0.5) }
            }
            assertEquals("fly", fly.mode)
            assertEquals(0f, fly.vy, 0f)
            fly.advance(1.0 / 120)
            assertTrue(fly.vy in -4f..-0.1f)
            assertTrue(abs(fly.vx) < 3f)
            assertFalse(fly.grounded)
        }
        assertTrue("Walking speed should vary between decisions", walkSpeeds.size > 8)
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

    @Test fun fallingAfterExpansionEventuallyResumesAutonomousDecisions() {
        val pet = PetMotionEngine(Random(5), only("walk")).apply {
            setBounds(500f, 500f); place(200f, 500f)
            setBounds(600f, 800f)
        }
        repeat(120 * 5) { pet.advance(1.0 / 120) }
        assertTrue(pet.grounded)
        assertEquals("walk", pet.mode)
        assertTrue(abs(pet.vx) > 1f)
        assertTrue(pet.secondsUntilDecision < 10.0)
    }

    @Test fun climbingWalksToWallContinuouslyThenTravelsAlongCeiling() {
        var sawCeilingTravel = false
        for (seed in 0..20) {
            val pet = PetMotionEngine(Random(seed), only("climb", speed = 2f, dwell = 10.0)).apply {
                setBounds(96f, 80f); place(48f, 80f)
                repeat(15) { wakeResting(1.0) }
            }
            assertEquals("walk", pet.mode)
            assertEquals("Choosing a wall must not move the pet", 48f, pet.x, 0f)
            var sawClimb = false
            var sawCeiling = false
            repeat(120 * 12) {
                val beforeX = pet.x; val beforeY = pet.y
                pet.advance(1.0 / 120)
                assertTrue("No horizontal teleport seed=$seed", abs(pet.x - beforeX) < 2f)
                // A later release from the ceiling can fall faster than the climbing speed.
                assertTrue("No vertical teleport seed=$seed", abs(pet.y - beforeY) < 4f)
                if (pet.mode == "climb") {
                    sawClimb = true
                    assertTrue(pet.x == 0f || pet.x == 96f)
                }
                if (pet.mode == "ceiling") {
                    sawCeiling = true
                    assertEquals(0f, pet.y, 0f)
                    assertFalse(pet.grounded)
                    if (abs(pet.x - beforeX) > 0.05f) sawCeilingTravel = true
                }
            }
            assertTrue("climb seed=$seed", sawClimb)
            assertTrue("ceiling seed=$seed", sawCeiling)
        }
        assertTrue("Some pets travel while others deliberately hang from the ceiling", sawCeilingTravel)
    }

    @Test fun flightTargetIsNearLaunchHeightRatherThanUninitializedScreenTop() {
        var tested = false
        for (seed in 0..100) {
            val pet = PetMotionEngine(Random(seed), only("fly")).apply {
                setBounds(1000f, 800f); place(500f, 800f)
                repeat(3) { wakeResting(0.5) }
            }
            if (pet.mode != "fly") continue
            repeat(120) { pet.advance(1.0 / 120) }
            assertTrue("Flight should steer near its launch height", pet.y in 620f..795f)
            assertEquals("fly", pet.mode)
            tested = true
        }
        assertTrue(tested)
    }

    @Test fun longSeededSimulationExploresEveryModeAndAttachedTransitionsWithoutTeleporting() {
        val modes = mutableSetOf<String>()
        var sawCeilingPause = false
        var sawDescent = false
        var sawDrop = false
        val jumps = mutableSetOf<Int>()
        val dwellTimes = mutableSetOf<Int>()
        for (seed in 0..15) {
            val pet = PetMotionEngine(Random(seed)).apply { setBounds(180f, 160f); place(90f, 160f) }
            var hangingFrames = 0
            repeat(120 * 180) {
                val beforeX = pet.x; val beforeY = pet.y; val beforeMode = pet.mode
                pet.advance(1.0 / 120)
                modes += pet.mode
                assertTrue("finite position seed=$seed", pet.x.isFinite() && pet.y.isFinite())
                assertTrue("finite velocity seed=$seed", pet.vx.isFinite() && pet.vy.isFinite())
                assertTrue(pet.x in 0f..180f && pet.y in 0f..160f)
                assertTrue("horizontal continuity seed=$seed", abs(pet.x - beforeX) < 4f)
                assertTrue("vertical continuity seed=$seed", abs(pet.y - beforeY) < 6f)
                hangingFrames = if (pet.mode == "ceiling" && abs(pet.vx) < 0.1f) hangingFrames + 1 else 0
                if (hangingFrames > 60) sawCeilingPause = true
                if (pet.mode == "climb" && pet.vy > 1f) sawDescent = true
                if (beforeMode in listOf("climb", "ceiling") && pet.mode == "jump") sawDrop = true
                if (beforeMode != "jump" && pet.mode == "jump" && pet.vy < -100f) jumps += pet.vy.toInt()
                if (beforeMode != pet.mode && pet.secondsUntilDecision < 100.0) {
                    dwellTimes += (pet.secondsUntilDecision * 10).toInt()
                }
            }
        }
        assertEquals(setOf("idle", "walk", "jump", "fly", "climb", "ceiling"), modes)
        assertTrue(sawCeilingPause)
        assertTrue(sawDescent)
        assertTrue(sawDrop)
        assertTrue(jumps.size > 8)
        assertTrue(dwellTimes.size > 12)
    }

    @Test fun attachedLongSimulationMatchesAtAllDisplayRates() {
        for (seed in listOf(0, 31, 999)) {
            fun simulate(rate: Int) = PetMotionEngine(Random(seed)).apply {
                setBounds(180f, 160f); place(90f, 160f)
                repeat(rate * 180) { advance(1.0 / rate) }
            }
            val expected = simulate(120)
            for (rate in listOf(15, 30, 60, 90)) {
                val actual = simulate(rate)
                assertEquals("mode seed=$seed rate=$rate", expected.mode, actual.mode)
                assertEquals(expected.gaitPhase, actual.gaitPhase, 0.00001)
                assertEquals(expected.x, actual.x, 0.001f)
                assertEquals(expected.y, actual.y, 0.001f)
                assertEquals(expected.vx, actual.vx, 0.001f)
                assertEquals(expected.vy, actual.vy, 0.001f)
                assertEquals(expected.secondsUntilDecision, actual.secondsUntilDecision, 0.00001)
            }
        }
    }

    @Test fun releasingOrPlayingWhileAttachedDetachesAndBoundsChangesRemainFinite() {
        for (attachedMode in listOf("climb", "ceiling")) {
            val pet = PetMotionEngine(Random(4), only("climb", speed = 2f, dwell = 10.0)).apply {
                setBounds(96f, 80f); place(48f, 80f)
            }
            var steps = 0
            while (pet.mode != attachedMode && steps++ < 120 * 30) pet.advance(1.0 / 120)
            assertEquals(attachedMode, pet.mode)
            val beforeX = pet.x; val beforeY = pet.y; val beforeDecision = pet.secondsUntilDecision
            repeat(500) { pet.pause() }
            assertEquals(beforeX, pet.x, 0f); assertEquals(beforeY, pet.y, 0f)
            assertEquals(beforeDecision, pet.secondsUntilDecision, 0.0)
            pet.release(0f, 0f, cancelled = true)
            assertEquals("jump", pet.mode)
            pet.advance(1.0 / 60)
            assertTrue(pet.y > beforeY)
            pet.play()
            assertEquals("jump", pet.mode)
            assertTrue(pet.vy < 0f)
            for ((width, height) in listOf(20f to 30f, 0f to 0f, 800f to 900f, 1f to 1f)) {
                pet.setBounds(width, height)
                repeat(240) { pet.advance(1.0 / 120) }
                assertTrue(pet.x in 0f..width && pet.y in 0f..height)
                assertTrue(pet.vx.isFinite() && pet.vy.isFinite())
            }
        }
    }

    @Test fun nonFiniteExternalInputCannotPoisonSimulation() {
        val pet = PetMotionEngine(Random(3))
        pet.setBounds(Float.NaN, Float.POSITIVE_INFINITY)
        pet.place(Float.NaN, Float.NEGATIVE_INFINITY)
        pet.release(Float.POSITIVE_INFINITY, Float.NaN)
        for (time in listOf(Double.NaN, Double.POSITIVE_INFINITY, -1.0, 0.0, 0.1)) pet.advance(time)
        assertEquals(0f, pet.x, 0f); assertEquals(0f, pet.y, 0f)
        assertEquals(0f, pet.vx, 0f); assertEquals(0f, pet.vy, 0f)
    }

    @Test fun resizeKeepsWallAttachmentAndDegenerateBoundsCancelTheApproach() {
        for (seed in 0..12) {
            val pet = PetMotionEngine(Random(seed), only("climb", speed = 2f, dwell = 10.0)).apply {
                setBounds(96f, 80f); place(48f, 80f)
            }
            var steps = 0
            while (pet.mode != "climb" && steps++ < 120 * 30) pet.advance(1.0 / 120)
            assertEquals("climb", pet.mode)
            val left = pet.x == 0f
            pet.setBounds(192f, 120f)
            assertEquals(if (left) 0f else 192f, pet.x, 0f)
            assertEquals("climb", pet.mode)
            repeat(30) { pet.advance(1.0 / 120) }
            assertEquals(if (left) 0f else 192f, pet.x, 0f)
            pet.setBounds(0f, 0f)
            assertEquals("idle", pet.mode)
            assertTrue(pet.resting)
            assertTrue(pet.secondsUntilDecision.isFinite())
        }
        val approaching = PetMotionEngine(Random(5), only("climb")).apply {
            setBounds(500f, 800f); place(250f, 800f)
            repeat(3) { wakeResting(0.5) }
        }
        assertEquals("walk", approaching.mode)
        approaching.setBounds(0f, 800f)
        assertEquals("idle", approaching.mode)
        assertTrue(approaching.resting)
    }
}
