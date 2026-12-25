package com.longu.ll

import kotlin.math.abs

/** One sample per render, never per vsync. Locomotion is supplied by physics;
 * this clock is only for secondary motion and turning the camera. */
internal class PetPoseClock3D(private val smoothTurns: Boolean) {
    var action = "idle"; private set
    var phase = -1.0; private set
    var seconds = 0.0; private set
    var yaw = 0.0; private set
    var targetYaw = 0.0; private set
    private var sampledAt = -1L
    private var started = false
    private var restartTime = false

    /** True invalidates a frame in flight. Pose progress alone must not starve rendering. */
    fun select(next: String, angle: Double, gait: Double, restart: Boolean = false): Boolean {
        val changed = action != next || restart
        val sameClimb = (action == "wallclimb" && next == "wallgrip") ||
            (action == "wallgrip" && next == "wallclimb")
        if (restart || (changed && !sameClimb)) restartTime = true
        action = next
        targetYaw = angle
        phase = gait
        return changed
    }

    fun pause() { sampledAt = -1L }

    /** Null leaves a visible static preview unscheduled until another manual turn. */
    fun frameInterval(prompt: Boolean, still: Boolean): Long? = when {
        prompt || targetYaw != yaw -> 45L
        still -> null
        action == "idle" || action == "wallgrip" -> 160L
        else -> 45L
    }

    fun sample(now: Long) {
        val dt = if (sampledAt < 0L) 0.0 else (now - sampledAt).coerceIn(0L, 180L) / 1000.0
        sampledAt = now
        seconds = if (restartTime) 0.0 else seconds + dt
        restartTime = false
        val delta = ((targetYaw - yaw) % 360.0 + 540.0) % 360.0 - 180.0
        val step = 420.0 * dt
        // Set the exact requested representation on arrival (e.g. -180 and +180
        // are equivalent). Otherwise an idle pose could keep fast-rendering forever.
        yaw = if (!smoothTurns || !started || abs(delta) <= step) targetYaw
            else (yaw + delta.coerceIn(-step, step)) % 360.0
        started = true
    }
}
