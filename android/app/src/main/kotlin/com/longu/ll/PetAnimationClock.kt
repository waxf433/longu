package com.longu.ll

/** Main-thread playback state, independent of Android scheduling and bitmap ownership. */
internal class PetAnimationClock {
    private var animations: Map<String, List<Int>> = emptyMap()
    private var generation = 0L
    private var pendingGeneration: Long? = null
    private var deadline = 0L
    // Only populated for built-in locomotion. Other animations keep their authored timer.
    private var strideEnds: IntArray? = null
    private var paused = false
    private var closed = false
    var action = ""
        private set
    var index = 0
        private set
    var facingLeft = false
        private set
    private val durations get() = animations[action].orEmpty()
    val active get() = !closed && !paused && durations.isNotEmpty()
    val distanceDriven get() = strideEnds != null

    fun load(value: Map<String, List<Int>>, now: Long) {
        if (closed) return
        generation++
        animations = value
        strideEnds = null
        action = ""
        index = 0
        select("idle", now)
    }

    fun select(requested: String, now: Long, phase: Double = -1.0): Boolean {
        if (closed) return false
        val hasPhase = phase >= 0.0 && phase < 1.0
        // A grip freezes the current pull, not the first frame of a new action.
        // Stay on the same track so the timer stays off and an in-flight decode survives.
        val selected = when {
            requested == "wallgrip" && hasPhase && animations.containsKey("wallclimb") -> "wallclimb"
            animations.containsKey(requested) -> requested
            else -> "idle"
        }
        val track = animations[selected] ?: return false
        if (track.isEmpty()) return false
        val byDistance = (selected == "walk" || selected == "wallclimb") &&
            track.size > 1 && hasPhase
        val changed = selected != action || byDistance != (strideEnds != null)
        if (changed) {
            generation++
            action = selected
            index = 0
            strideEnds = if (byDistance) {
                var total = 0
                IntArray(track.size) { i ->
                    total += track[i]
                    total
                }
            } else null
            if (!byDistance) restartDuration(now)
        }
        val ends = strideEnds ?: return changed
        if (paused && !changed) return false
        // The frame durations are relative weights. Skip directly to the current
        // pose after a stall; normal stride progress must not invalidate a slow decode.
        val hit = ends.binarySearch((phase * ends.last()).toInt() + 1)
        val next = if (hit >= 0) hit else hit.inv()
        if (!changed && next == index) return false
        index = next
        return true
    }

    fun setPaused(value: Boolean, now: Long): Boolean {
        if (closed || paused == value) return false
        paused = value
        // A result from before screen-off must never update the view, even after resume.
        generation++
        if (!paused && strideEnds == null) restartDuration(now)
        return true
    }

    /** Direction changes invalidate pixels, but must not restart or advance the timeline. */
    fun setFacing(left: Boolean): Boolean {
        if (closed || facingLeft == left) return false
        facingLeft = left
        generation++
        return true
    }

    fun tick(now: Long): Boolean {
        if (strideEnds != null || !active || now < deadline) return false
        index = (index + 1) % durations.size
        // Advance once after a stall; neither paused time nor missed frames are replayed.
        restartDuration(now)
        return true
    }

    fun delay(now: Long): Long? = if (strideEnds == null && active) (deadline - now).coerceAtLeast(1L) else null

    /** Keep the slot occupied across pause/load/select until the actual decode returns. */
    fun beginDecode(): Long? {
        if (!active || pendingGeneration != null) return null
        return generation.also { pendingGeneration = it }
    }

    fun finishDecode(requestedGeneration: Long): Boolean {
        if (pendingGeneration != requestedGeneration) return false
        pendingGeneration = null
        return active && generation == requestedGeneration
    }

    fun close() {
        closed = true
        generation++
        animations = emptyMap()
        strideEnds = null
        action = ""
        index = 0
    }

    private fun restartDuration(now: Long) {
        deadline = now + (durations.getOrNull(index) ?: 0)
    }
}
