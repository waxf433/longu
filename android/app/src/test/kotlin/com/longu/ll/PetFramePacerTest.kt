package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.roundToLong
import kotlin.random.Random

class PetFramePacerTest {
    private fun ticks(display: Int, target: Int, seconds: Int = 4): List<Double> {
        val pacer = PetFramePacer().apply { configure(target, display.toFloat()) }
        return (0..display * seconds).mapNotNull {
            pacer.frame((it * 1_000_000_000.0 / display).roundToLong())
        }
    }

    @Test fun matches60And90And120HzDisplays() {
        for (display in listOf(60, 90, 120)) {
            val frames = ticks(display, 120)
            assertEquals(display * 4 + 1, frames.size)
            assertEquals(4.0, frames.sum(), 0.000001)
        }
    }

    @Test fun fractionalRatiosPreserveTargetAverage() {
        for ((display, target) in listOf(120 to 90, 120 to 50, 90 to 60, 90 to 37, 60 to 24)) {
            val frames = ticks(display, target, 10)
            assertEquals("$target on $display", target * 10 + 1, frames.size)
            assertEquals(10.0, frames.sum(), 0.000001)
        }
    }

    @Test fun resetAndRateChangesDiscardPausedTime() {
        val pacer = PetFramePacer()
        assertEquals(0.0, pacer.frame(10_000_000L)!!, 0.0)
        pacer.reset()
        assertEquals(0.0, pacer.frame(80_000_000_000L)!!, 0.0)
        pacer.configure(90, 120f)
        assertEquals(0.0, pacer.frame(90_000_000_000L)!!, 0.0)
        assertNull(pacer.frame(90_000_000_001L))
    }

    @Test fun missedVsyncDoesNotCreateCatchUpFrames() {
        val pacer = PetFramePacer().apply { configure(60, 120f) }
        pacer.frame(0)
        assertEquals(0.1, pacer.frame(10_000_000_000L)!!, 0.0)
        repeat(100) { assertNull(pacer.frame(10_000_000_000L)) }
        assertNull(pacer.frame(10_008_333_333L))
        assertNotNull(pacer.frame(10_016_666_667L))
    }

    @Test fun higherDisplayRefreshDoesNotMakePhysicsFaster() {
        fun simulate(display: Int, target: Int): PetMotionEngine {
            val pet = PetMotionEngine(Random(4)).apply {
                setBounds(3000f, 3000f); place(1000f, 100f); release(600f, -200f)
            }
            ticks(display, target, 1).forEach { pet.advance(it) }
            return pet
        }
        val reference = simulate(120, 120)
        for ((display, target) in listOf(60 to 15, 60 to 60, 90 to 60, 120 to 90)) {
            val pet = simulate(display, target)
            assertEquals(reference.x, pet.x, 0.001f)
            assertEquals(reference.y, pet.y, 0.001f)
        }
    }

    @Test fun invalidConfigurationFallsBackAndClamps() {
        val pacer = PetFramePacer()
        pacer.configure(1000, Float.NaN)
        assertEquals(60.0, pacer.effectiveHz, 0.0)
        pacer.configure(1, 120f)
        assertEquals(15.0, pacer.effectiveHz, 0.0)
        pacer.configure(120, 90f)
        assertEquals(90.0, pacer.effectiveHz, 0.0)
    }
}
