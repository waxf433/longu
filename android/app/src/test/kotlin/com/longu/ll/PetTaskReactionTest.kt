package com.longu.ll

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PetTaskReactionTest {
    @Test fun runningSettlesOnlyWhenAvailableThenNeedsNoFrames() {
        val reaction = PetTaskReaction()
        reaction.onStatus("running", 100, available = false)
        assertFalse(reaction.update(200, running = true, available = false))
        assertFalse(reaction.animating)

        reaction.update(400, running = true, available = true)
        assertTrue(reaction.animating)
        assertTrue(reaction.update(520, running = true, available = true))
        assertTrue(reaction.scaleY < 0.96f)
        assertTrue(reaction.update(700, running = true, available = true))
        assertEquals(0.965f, reaction.scaleY, 0.001f)
        assertFalse(reaction.animating)
        assertFalse(reaction.update(900, running = true, available = true))
        assertTrue(reaction.update(1000, running = false, available = true))
        assertNeutral(reaction)
    }

    @Test fun successAnticipatesHopsWithinTheWindowAndReturnsToRest() {
        val reaction = PetTaskReaction()
        reaction.onStatus("succeeded", 100, available = true)
        for (elapsed in 0L..440L) {
            reaction.update(100 + elapsed, running = false, available = true)
            assertTrue(reaction.scaleY in 0.88f..1f)
            assertTrue(reaction.lift >= 0f && reaction.lift + reaction.scaleY <= 1f)
            assertEquals(elapsed < 440, reaction.animating)
        }
        assertNeutral(reaction)
        reaction.onStatus("succeeded", 1000, available = true)
        reaction.update(1195, running = false, available = true)
        assertEquals(0.10f, reaction.lift, 0.001f)
    }

    @Test fun failureIsSubtleAndOnlyActualFailureRecoils() {
        val reaction = PetTaskReaction()
        for (status in listOf("cancelled", "unknown", null)) {
            reaction.onStatus(status, 100, available = true)
            assertFalse(reaction.update(200, running = false, available = true))
            assertNeutral(reaction)
        }
        reaction.onStatus("failed", 300, available = true)
        assertTrue(reaction.update(430, running = false, available = true))
        assertTrue(reaction.scaleY in 0.90f..0.94f)
        assertEquals(0f, reaction.lift, 0f)
        assertTrue(reaction.animating)
        reaction.update(600, running = false, available = true)
        assertNeutral(reaction)
    }

    @Test fun unavailableTerminalEventsAreNeitherQueuedNorReplayedAfterInterruption() {
        val reaction = PetTaskReaction()
        for (status in listOf("succeeded", "failed")) {
            reaction.onStatus(status, 100, available = false)
            assertFalse(reaction.update(200, running = false, available = true))
            assertNeutral(reaction)
            reaction.onStatus(status, 300, available = true)
            assertTrue(reaction.update(400, running = false, available = true))
            assertTrue(reaction.update(450, running = false, available = false))
            assertNeutral(reaction)
            assertFalse(reaction.update(500, running = false, available = true))
        }
    }

    @Test fun newRunningStatusSupersedesATerminalAnimation() {
        val reaction = PetTaskReaction()
        reaction.onStatus("succeeded", 100, available = true)
        reaction.update(240, running = false, available = true)
        val previousLift = reaction.lift
        val previousScale = reaction.scaleY
        assertTrue(previousLift > 0f)
        reaction.onStatus("running", 250, available = true)
        assertFalse(reaction.update(250, running = true, available = true))
        assertTrue(reaction.animating)
        assertEquals(previousLift, reaction.lift, 0f)
        assertEquals(previousScale, reaction.scaleY, 0f)
        reaction.update(550, running = true, available = true)
        assertEquals(0f, reaction.lift, 0f)
        assertFalse(reaction.animating)
    }

    @Test fun terminalReactionsBlendFromTheAttentivePose() {
        for (status in listOf("succeeded", "failed")) {
            val reaction = PetTaskReaction()
            reaction.update(0, running = true, available = true)
            reaction.update(300, running = true, available = true)
            val scale = reaction.scaleY
            reaction.onStatus(status, 310, available = true)
            assertFalse(reaction.update(310, running = false, available = true))
            assertEquals(scale, reaction.scaleY, 0f)
            assertTrue(reaction.animating)
        }
    }

    private fun assertNeutral(reaction: PetTaskReaction) {
        assertEquals(1f, reaction.scaleY, 0f)
        assertEquals(0f, reaction.lift, 0f)
        assertFalse(reaction.animating)
    }
}
