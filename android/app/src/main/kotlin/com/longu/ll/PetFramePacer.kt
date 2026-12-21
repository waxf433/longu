package com.longu.ll

import kotlin.math.floor

/** Selects display vsyncs without scheduling timers or replaying missed frames. */
internal class PetFramePacer {
    var effectiveHz = 60.0; private set
    private var deadline = Double.NaN
    private var lastFrame = Long.MIN_VALUE

    fun configure(targetHz: Int, displayHz: Float) {
        val available = if (displayHz.isFinite() && displayHz >= 1f) displayHz.toDouble() else 60.0
        val rate = minOf(targetHz.coerceIn(15, 120).toDouble(), available)
        if (rate != effectiveHz) { effectiveHz = rate; reset() }
    }

    fun reset() { deadline = Double.NaN; lastFrame = Long.MIN_VALUE }

    /** Null skips this vsync. First frame after resume has zero elapsed time. */
    fun frame(frameTimeNanos: Long): Double? {
        val now = frameTimeNanos.toDouble()
        val period = 1_000_000_000.0 / effectiveHz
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
