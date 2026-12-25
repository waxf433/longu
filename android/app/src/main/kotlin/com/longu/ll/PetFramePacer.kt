package com.longu.ll

import kotlin.math.floor

/** Choreographer already caps callbacks at the actual display rate. Only apply
 * the user's ceiling here; adaptive refresh changes must not reset physics. */
internal class PetFramePacer {
    var targetHz = 60; private set
    private var period = 1_000_000_000.0 / targetHz
    private var deadline = Double.NaN
    private var lastFrame = Long.MIN_VALUE

    fun configure(requestedHz: Int) {
        val rate = requestedHz.coerceIn(15, 120)
        if (rate == targetHz) return
        targetHz = rate
        period = 1_000_000_000.0 / rate
        reset()
    }

    fun reset() { deadline = Double.NaN; lastFrame = Long.MIN_VALUE }

    /** Null skips this vsync. First frame after resume has zero elapsed time. */
    fun frame(frameTimeNanos: Long): Double? {
        val now = frameTimeNanos.toDouble()
        if (lastFrame == Long.MIN_VALUE || frameTimeNanos < lastFrame) {
            lastFrame = frameTimeNanos
            deadline = now + period
            return 0.0
        }
        // Floating-point division and integer vsync timestamps may differ by a few ns.
        if (now + 1_000.0 < deadline) return null
        val dt = (frameTimeNanos - lastFrame) / 1_000_000_000.0
        lastFrame = frameTimeNanos
        deadline += (floor(((now + 1_000.0 - deadline) / period)).coerceAtLeast(0.0) + 1.0) * period
        return dt.coerceIn(0.0, 0.1)
    }
}
