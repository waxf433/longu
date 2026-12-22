package com.longu.ll

/** Main-thread playback state, independent of Android scheduling and bitmap ownership. */
internal class PetAnimationClock {
    private var animations: Map<String, List<Int>> = emptyMap()
    private var generation = 0L
    private var pendingGeneration: Long? = null
    private var deadline = 0L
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

    fun load(value: Map<String, List<Int>>, now: Long) {
        if (closed) return
        generation++
        animations = value
        action = ""
        index = 0
        select("idle", now)
    }

    fun select(requested: String, now: Long): Boolean {
        if (closed) return false
        val selected = if (animations.containsKey(requested)) requested else "idle"
        if (selected == action || animations[selected].isNullOrEmpty()) return false
        generation++
        action = selected
        index = 0
        restartDuration(now)
        return true
    }

    fun setPaused(value: Boolean, now: Long): Boolean {
        if (closed || paused == value) return false
        paused = value
        // A result from before screen-off must never update the view, even after resume.
        generation++
        if (!paused) restartDuration(now)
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
        if (!active || now < deadline) return false
        index = (index + 1) % durations.size
        // Advance once after a stall; neither paused time nor missed frames are replayed.
        restartDuration(now)
        return true
    }

    fun delay(now: Long): Long? = if (active) (deadline - now).coerceAtLeast(1L) else null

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
        action = ""
        index = 0
    }

    private fun restartDuration(now: Long) {
        deadline = now + (durations.getOrNull(index) ?: 0)
    }
}
