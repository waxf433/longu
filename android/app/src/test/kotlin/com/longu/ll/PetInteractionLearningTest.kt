package com.longu.ll

import kotlin.random.Random
import org.junit.Assert.*
import org.junit.Test

class PetInteractionLearningTest {
    private fun PetInteractionLearning.repeatAction(action: String, times: Int): PetInteractionLearning {
        var result = this
        repeat(times) { result = result.record(action) }
        return result
    }

    @Test fun defaultOffIgnoresExplicitActionsAndPreviouslyStoredScores() {
        val off = PetInteractionLearning.restore(false, 40, 8, 0)
        assertSame(off, off.repeatAction("play", 150))
        assertSame(off, off.repeatAction("feed", 150))
        assertSame(off, off.repeatAction("pet", 150))
        assertEquals(mapOf("enabled" to false, "hasLearned" to false, "preferredAction" to ""), off.state())
        assertEquals(0, off.playAffinity)
    }

    @Test fun onlyAllowlistedActionsAddEvidenceAndNoPreferenceIsGuessedFromOneAction() {
        val empty = PetInteractionLearning.restore(true)
        assertSame(empty, empty.record("Play"))
        assertSame(empty, empty.record("drag"))
        assertSame(empty, empty.record(""))
        val firstPlay = empty.record("play")
        assertTrue(firstPlay.hasLearned)
        assertEquals("", firstPlay.preferredAction)
        assertEquals(0, firstPlay.playAffinity)
        assertSame(firstPlay, firstPlay.record("chat"))
    }

    @Test fun eachExplicitActionCanWinButMixedEvidenceRemainsNeutral() {
        val empty = PetInteractionLearning.restore(true)
        for ((action, expectedBias) in listOf("pet" to -1, "play" to 1, "feed" to -1)) {
            val learned = empty.repeatAction(action, 20)
            assertEquals(action, learned.preferredAction)
            assertEquals(expectedBias, learned.playAffinity)
        }
        var mixed = empty
        repeat(150) { mixed = mixed.record("pet").record("play").record("feed") }
        assertTrue(mixed.hasLearned)
        assertEquals("", mixed.preferredAction)
        assertEquals(0, mixed.playAffinity)
    }

    @Test fun scoresStayBoundedAndNewInteractionsReplaceAnOldPreference() {
        val learned = PetInteractionLearning.restore(true).repeatAction("play", 10_000)
        assertEquals("play", learned.preferredAction)
        assertTrue(learned.playScore <= PetInteractionLearning.MAX_TOTAL_SCORE)
        var adapting = learned
        repeat(20) {
            adapting = adapting.record("feed")
            assertTrue(adapting.petScore + adapting.playScore + adapting.feedScore <= PetInteractionLearning.MAX_TOTAL_SCORE)
        }
        assertTrue(adapting.playScore < learned.playScore)
        assertEquals("feed", adapting.preferredAction)
        assertEquals(-1, adapting.playAffinity)
    }

    @Test fun resetPreservesOptInButDisableClearsEvidenceAndReenableStartsEmpty() {
        val learned = PetInteractionLearning.restore(true).repeatAction("play", 20)
        assertSame(learned, learned.withEnabled(true))
        val reset = learned.reset()
        assertTrue(reset.enabled)
        assertFalse(reset.hasLearned)
        assertEquals(0, reset.playAffinity)
        val disabled = learned.withEnabled(false)
        assertSame(disabled, disabled.reset())
        assertFalse(disabled.enabled)
        assertFalse(disabled.hasLearned)
        assertEquals(reset.state(), disabled.withEnabled(true).state())
        assertEquals(0, disabled.record("play").playAffinity)
    }

    @Test fun validPersistedScoresRestoreButCorruptScoresAreNeutral() {
        val original = PetInteractionLearning.restore(true).repeatAction("play", 20).record("pet")
        val restored = PetInteractionLearning.restore(true, original.petScore, original.playScore, original.feedScore)
        assertEquals(original.state(), restored.state())
        assertEquals(original.playAffinity, restored.playAffinity)
        for ((pet, play, feed) in listOf(Triple(-1, 40, 0), Triple(0, Int.MAX_VALUE, 0), Triple(40, 40, 0))) {
            val invalid = PetInteractionLearning.restore(true, pet, play, feed)
            assertTrue(invalid.enabled)
            assertFalse(invalid.hasLearned)
            assertEquals(0, invalid.playAffinity)
        }
    }

    @Test fun affinityChangesOnlyOneTicketAndNeutralRestoresTheDefaultChoices() {
        fun jumpTickets(vararg affinities: Int) = (0 until 15).filter { ticket ->
            val motion = PetMotionEngine(object : Random() {
                override fun nextBits(bitCount: Int): Int = 0
                override fun nextInt(until: Int): Int = if (until == 15) ticket else 0
            })
            motion.setBounds(400f, 400f)
            motion.place(200f, 400f)
            affinities.forEach { motion.setPlayAffinity(it) }
            // Changing the affinity should neither move the pet nor touch its existing decision time.
            assertTrue(motion.resting)
            assertEquals(1.4, motion.secondsUntilDecision, 0.0)
            repeat(2) { motion.wakeResting(1.0) }
            motion.mode == "jump"
        }
        assertEquals(listOf(8, 9), jumpTickets())
        assertEquals(listOf(7, 8, 9), jumpTickets(Int.MAX_VALUE))
        assertEquals(listOf(9), jumpTickets(Int.MIN_VALUE))
        assertEquals(jumpTickets(), jumpTickets(1, 0))
    }

    @Test fun learnedBiasDoesNotChangeDragReleaseOrExplicitPlay() {
        val neutral = PetMotionEngine(Random(5))
        val learned = PetMotionEngine(Random(5)).apply { setPlayAffinity(1) }
        fun compare() {
            assertEquals(neutral.mode, learned.mode)
            assertEquals(neutral.x, learned.x, 0f)
            assertEquals(neutral.y, learned.y, 0f)
            assertEquals(neutral.vx, learned.vx, 0f)
            assertEquals(neutral.vy, learned.vy, 0f)
        }
        listOf(neutral, learned).forEach {
            it.setBounds(400f, 400f)
            it.place(100f, 300f)
            it.release(80f, 35f)
            it.advance(0.1)
        }
        compare()
        listOf(neutral, learned).forEach { it.play(); it.advance(0.1) }
        compare()
    }
}
