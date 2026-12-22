package com.longu.ll

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sin
import kotlin.random.Random

/** All distances are dp and all velocities dp/s. No Android or wall-clock dependencies. */
internal class PetMotionEngine(private val random: Random = Random.Default) {
    var x = 0f; private set
    var y = 0f; private set
    var vx = 0f; private set
    var vy = 0f; private set
    var facing = 1f; private set
    var mode = "idle"; private set
    var squash = 0f; private set
    var grounded = false; private set
    private var right = 0f
    private var floor = 0f
    private var elapsed = 0.0
    private var remainder = 0.0
    private var decisionAt = 1.4
    private var direction = 1f
    private var flightHeight = 0f
    private var allowBounce = true
    private var facingCandidate = 1f
    private var facingTime = 0f
    private var climbDirection = -1f

    val resting: Boolean get() = grounded && mode == "idle" && abs(vx) < 0.5f && squash < 0.001f
    val secondsUntilDecision: Double get() = (decisionAt - elapsed).coerceAtLeast(0.0)

    fun setBounds(maxX: Float, maxY: Float) {
        right = maxX.coerceAtLeast(0f)
        floor = maxY.coerceAtLeast(0f)
        x = x.coerceIn(0f, right)
        y = y.coerceIn(0f, floor)
        grounded = y >= floor && vy >= 0f && mode != "fly"
        if (right == 0f) vx = 0f
        if (floor == 0f) { vy = 0f; grounded = true }
    }

    fun place(newX: Float, newY: Float) {
        x = newX.coerceIn(0f, right)
        y = newY.coerceIn(0f, floor)
        vx = 0f; vy = 0f
        grounded = y >= floor
        mode = "idle"
        squash = 0f
        remainder = 0.0
    }

    /** Pause freezes both decisions and integration; resuming never consumes paused time. */
    fun pause() { remainder = 0.0 }

    fun release(rawVx: Float, rawVy: Float, cancelled: Boolean = false) {
        vx = if (cancelled) 0f else (rawVx * 0.28f).coerceIn(-260f, 260f)
        vy = if (cancelled) 0f else (rawVy * 0.28f).coerceIn(-360f, 360f)
        grounded = y >= floor && vy >= 0f
        if (grounded) vy = 0f
        mode = if (grounded) "idle" else "jump"
        allowBounce = true
        decisionAt = elapsed + 1.8
        pause()
    }

    /** Explicit play may launch; autonomous jumps are only ever chosen on the ground. */
    fun play() {
        mode = "jump"
        vy = -340f
        vx += facing * 65f
        grounded = false
        allowBounce = true
        decisionAt = elapsed + 1.8
    }

    fun advance(seconds: Double) {
        if (!seconds.isFinite() || seconds <= 0.0) return
        // A blocked UI thread can catch up at most 100 ms, never jump across the display.
        remainder += seconds.coerceAtMost(0.1)
        while (remainder + 1e-9 >= STEP) {
            integrate(STEP.toFloat())
            remainder -= STEP
        }
    }

    /** Idle has no physical work; a low-frequency service timer can advance its decision clock. */
    fun wakeResting(seconds: Double) {
        if (!resting || seconds <= 0.0 || !seconds.isFinite()) return
        elapsed += seconds.coerceAtMost(1.0)
        if (elapsed >= decisionAt) decide()
    }

    private fun decide() {
        if (!grounded) {
            if (mode == "fly") mode = "jump"
            decisionAt = elapsed + 0.8
            return
        }
        direction = if (random.nextBoolean()) 1f else -1f
        mode = when (random.nextInt(12)) {
            in 0..3 -> "idle"
            in 4..7 -> "walk"
            8 -> "jump"
            9 -> "climb"
            else -> "fly"
        }
        decisionAt = elapsed + random.nextDouble(1.6, 3.6)
        if (mode == "jump") { vy = -310f; grounded = false; allowBounce = true }
        if (mode == "fly" && floor > 0f) {
            flightHeight = (y - minOf(120f, floor * 0.3f)).coerceIn(0f, floor)
            grounded = false
        }
        if (mode == "climb" && right > 0f && floor > 0f) {
            // Shimeji-style edge climbing: attach to the nearest screen edge.
            x = if (x <= right / 2f) 0f else right
            facing = if (x == 0f) 1f else -1f
            vx = 0f
            climbDirection = if (y >= floor) -1f else if (y <= 0f) 1f else if (random.nextBoolean()) -1f else 1f
            grounded = false
        }
    }

    private fun integrate(dt: Float) {
        elapsed += STEP
        if (elapsed >= decisionAt) decide()
        if (mode == "climb" && right > 0f && floor > 0f) {
            x = if (x <= right / 2f) 0f else right
            vx = 0f
            vy += (climbDirection * 34f - vy) * (1f - exp(-4f * dt))
            val nextY = y + vy * dt
            if (nextY <= 0f || nextY >= floor) {
                y = nextY.coerceIn(0f, floor)
                mode = "idle"
                grounded = y >= floor
                vy = 0f
                decisionAt = elapsed + 0.7
            } else {
                grounded = false
            }
        } else if (mode == "fly" && floor > 0f) {
            val targetY = flightHeight + sin(elapsed * 2.6).toFloat() * minOf(9f, floor * 0.08f)
            val desiredVy = ((targetY - y) * 2.2f).coerceIn(-95f, 95f)
            vy += (desiredVy - vy) * (1f - exp(-3.5f * dt))
            val desiredVx = direction * (70f + 7f * sin(elapsed * 1.7).toFloat())
            vx += (desiredVx - vx) * (1f - exp(-2.8f * dt))
        } else {
            val target = if (grounded && mode == "walk") direction * 38f else 0f
            if (grounded) vx = approach(vx, target, (if (mode == "walk") 130f else 170f) * dt)
            else { vx *= exp(-0.65f * dt); vy += 720f * dt }
        }
        x += vx * dt
        y += vy * dt
        if (right <= 0f) { x = 0f; vx = 0f }
        else if (x < 0f) {
            x = 0f
            if (vx < 0f) vx = -vx * 0.38f
            direction = 1f
        } else if (x > right) {
            x = right
            if (vx > 0f) vx = -vx * 0.38f
            direction = -1f
        }
        if (y < 0f) { y = 0f; if (vy < 0f) vy = -vy * 0.25f }
        if (y >= floor) {
            y = floor
            if (!grounded && vy > 0f) {
                val impact = vy
                squash = maxOf(squash, (impact / 1800f).coerceIn(0.02f, 0.18f))
                // Only one small rebound per flight, then settle without micro-bouncing forever.
                if (allowBounce && impact > 180f && floor > 0f) {
                    vy = -minOf(impact * 0.16f, 65f)
                    allowBounce = false
                    grounded = false
                } else {
                    vy = 0f; grounded = true
                    if (mode == "jump") { mode = "idle"; decisionAt = maxOf(decisionAt, elapsed + 0.65) }
                }
            } else if (floor == 0f || mode != "fly") { vy = 0f; grounded = true }
        } else grounded = false
        squash *= exp(-11f * dt)
        if (squash < 0.001f) squash = 0f
        // Require sustained, visible travel before turning, avoiding a one-frame wall flicker.
        if (abs(vx) > 8f) {
            val candidate = if (vx > 0f) 1f else -1f
            if (candidate != facingCandidate) { facingCandidate = candidate; facingTime = 0f }
            facingTime += dt
            if (facingTime >= 0.12f) facing = candidate
        } else facingTime = 0f
    }

    private fun approach(value: Float, target: Float, delta: Float): Float =
        if (value < target) minOf(value + delta, target) else maxOf(value - delta, target)

    companion object { private const val STEP = 1.0 / 240.0 }
}
