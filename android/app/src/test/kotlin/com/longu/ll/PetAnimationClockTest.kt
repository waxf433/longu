package com.longu.ll

import org.junit.Assert.*
import org.junit.Test

class PetAnimationClockTest {
    private val animations = mapOf("idle" to listOf(100, 250, 80), "pet" to listOf(400, 120))

    @Test fun loadSelectAndFallbackStartAtFirstFrame() {
        val clock = PetAnimationClock()
        clock.load(animations, 1000)
        assertEquals("idle", clock.action)
        assertEquals(100L, clock.delay(1000))
        assertTrue(clock.tick(1100))
        assertEquals(1, clock.index)
        assertTrue(clock.select("pet", 1200))
        assertEquals(0, clock.index)
        assertEquals(400L, clock.delay(1200))
        assertFalse(clock.select("pet", 1250))
        assertEquals(350L, clock.delay(1250))
        assertTrue(clock.select("missing", 1300))
        assertEquals("idle", clock.action)
        assertEquals(100L, clock.delay(1300))
    }

    @Test fun distanceDrivenFramesRespectRelativeDurationsWithoutRunningATimer() {
        val clock = PetAnimationClock()
        clock.load(animations + ("walk" to listOf(100, 200, 100)), 0)
        assertTrue(clock.select("walk", 0, 0.0))
        assertNull(clock.delay(0))
        assertFalse(clock.tick(9999))
        assertFalse(clock.select("walk", 9999, 0.24))
        val decode = clock.beginDecode()!!
        assertTrue(clock.select("walk", 10000, 0.25))
        assertEquals(1, clock.index)
        assertFalse(clock.select("walk", 10010, 0.74))
        assertTrue(clock.select("walk", 10020, 0.75))
        assertEquals(2, clock.index)
        assertTrue(clock.finishDecode(decode))
        assertTrue(clock.select("walk", 10030, 0.01))
        assertEquals(0, clock.index)
        assertTrue(clock.select("walk", 10040))
        assertEquals(100L, clock.delay(10040))
        assertTrue(clock.tick(10140))
    }

    @Test fun gripInteractionsAndImportedAnimationsKeepTheirOwnClock() {
        val clock = PetAnimationClock()
        clock.load(animations + ("wallclimb" to List(6) { 115 }), 0)
        assertTrue(clock.select("wallclimb", 10, 0.55))
        assertEquals(3, clock.index)
        clock.setFacing(true)
        clock.setPaused(true, 20)
        assertFalse(clock.select("wallclimb", 100, 0.9))
        clock.setPaused(false, 1000)
        assertEquals(3, clock.index)
        assertNull(clock.delay(1000))
        assertTrue(clock.select("pet", 1000, 0.8))
        assertEquals(400L, clock.delay(1000))
        assertTrue(clock.select("walk", 1010, 0.8)) // Missing track falls back to timed idle.
        assertEquals("idle", clock.action)
        assertEquals(100L, clock.delay(1010))
        clock.load(animations + ("walk" to listOf(90, 130)), 2000)
        assertTrue(clock.select("walk", 2000))
        assertEquals(90L, clock.delay(2000))
        assertTrue(clock.tick(2090))
        assertEquals(130L, clock.delay(2090))
    }

    @Test fun pauseRetainsCurrentFrameAndResumeRestartsItsFullDuration() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        clock.tick(100)
        clock.setPaused(true, 160)
        assertFalse(clock.active)
        assertNull(clock.delay(10000))
        assertFalse(clock.tick(10000))
        assertNull(clock.beginDecode())
        assertEquals(1, clock.index)
        clock.setPaused(false, 10000)
        assertEquals(1, clock.index)
        assertEquals(250L, clock.delay(10000))
        assertFalse(clock.tick(10249))
        assertTrue(clock.tick(10250))
        assertEquals(2, clock.index)
    }

    @Test fun loadAndSelectWhileInitiallyPausedNeverActivateClockOrDecode() {
        val clock = PetAnimationClock()
        clock.setPaused(true, 0)
        clock.load(animations, 10)
        clock.select("pet", 20)
        assertEquals("pet", clock.action)
        assertNull(clock.delay(20))
        assertNull(clock.beginDecode())
        clock.load(mapOf("idle" to listOf(600), "pet" to listOf(700)), 30)
        clock.select("pet", 40)
        assertNull(clock.delay(40))
        assertNull(clock.beginDecode())
        clock.setPaused(false, 100000)
        assertEquals("pet", clock.action)
        assertEquals(0, clock.index)
        assertEquals(700L, clock.delay(100000))
    }

    @Test fun repeatedScreenStateDoesNotRestartDurationAndStallsAdvanceOnce() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        assertFalse(clock.setPaused(false, 50))
        assertEquals(50L, clock.delay(50))
        assertTrue(clock.tick(100000))
        assertEquals(1, clock.index)
        assertEquals(250L, clock.delay(100000))
        assertFalse(clock.tick(100000))
    }

    @Test fun staleDecodeAfterPauseAndResumeIsRejectedBeforeOpeningNewSlot() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        val old = clock.beginDecode()!!
        clock.setPaused(true, 20)
        assertNull(clock.beginDecode())
        clock.setPaused(false, 10000)
        assertNull(clock.beginDecode())
        assertFalse(clock.finishDecode(old))
        val resumed = clock.beginDecode()!!
        assertFalse(clock.finishDecode(old))
        assertNull(clock.beginDecode())
        assertTrue(clock.finishDecode(resumed))
    }

    @Test fun completionWhilePausedDoesNotActivatePlayback() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        val old = clock.beginDecode()!!
        clock.setPaused(true, 20)
        assertFalse(clock.finishDecode(old))
        assertNull(clock.beginDecode())
        assertNull(clock.delay(10000))
    }

    @Test fun loadAndSelectNeverReleaseOutstandingDecodeSlotEarly() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        val old = clock.beginDecode()!!
        repeat(20) {
            clock.load(animations, it.toLong())
            clock.select("pet", it.toLong())
            assertNull(clock.beginDecode())
        }
        assertFalse(clock.finishDecode(old))
        val current = clock.beginDecode()!!
        assertTrue(clock.finishDecode(current))
    }

    @Test fun closeRejectsLateDecodeAndCannotBeReactivated() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        val old = clock.beginDecode()!!
        clock.close()
        assertFalse(clock.finishDecode(old))
        clock.setPaused(false, 1000)
        clock.load(animations, 1000)
        assertFalse(clock.select("pet", 1000))
        assertNull(clock.beginDecode())
        assertNull(clock.delay(1000))
        assertFalse(clock.tick(1000))
    }

    @Test fun unloadingWhilePausedRemainsEmptyAfterResume() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        clock.setPaused(true, 10)
        clock.load(emptyMap(), 20)
        clock.setPaused(false, 1000)
        assertFalse(clock.active)
        assertNull(clock.delay(1000))
        assertNull(clock.beginDecode())
    }

    @Test fun turningInvalidatesDecodeWithoutRestartingTimelineOrReleasingSlot() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        clock.tick(100)
        val right = clock.beginDecode()!!
        assertTrue(clock.setFacing(true))
        assertTrue(clock.facingLeft)
        assertFalse(clock.setFacing(true))
        assertEquals(1, clock.index)
        assertEquals(200L, clock.delay(150))
        assertNull(clock.beginDecode())
        assertFalse(clock.finishDecode(right))
        val left = clock.beginDecode()!!
        assertTrue(clock.finishDecode(left))
        assertTrue(clock.tick(350))
        assertEquals(2, clock.index)
    }

    @Test fun slowDecodeRemainsUsableAfterSeveralFrameDeadlines() {
        val clock = PetAnimationClock()
        clock.load(animations, 0)
        val decode = clock.beginDecode()!!
        assertTrue(clock.tick(100))
        assertTrue(clock.tick(350))
        assertTrue(clock.tick(430))
        assertNull(clock.beginDecode())
        // A useful late frame must be presentable; waiting for an exact frame index can starve.
        assertTrue(clock.finishDecode(decode))
        assertNotNull(clock.beginDecode())
    }

    @Test fun directionWhilePausedIsRetainedWithoutDecodingAndClosedIgnoresTurns() {
        val clock = PetAnimationClock()
        clock.setPaused(true, 0)
        clock.load(animations, 0)
        assertTrue(clock.setFacing(true))
        assertNull(clock.beginDecode())
        clock.setPaused(false, 1000)
        assertTrue(clock.facingLeft)
        assertEquals(100L, clock.delay(1000))
        clock.close()
        assertFalse(clock.setFacing(false))
        assertNull(clock.beginDecode())
    }
}
