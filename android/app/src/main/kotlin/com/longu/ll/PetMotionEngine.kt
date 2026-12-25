package com.longu.ll

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sin
import kotlin.random.Random

/** All distances are dp and all velocities dp/s. No Android or wall-clock dependencies. */
internal class PetMotionEngine(
    private val random: Random = Random.Default,
    private val config: Config = Config(),
) {
    /** Weights also let simulations isolate a behavior without replacing the random source. */
    data class Config(
        val idleWeight: Int = 4,
        val walkWeight: Int = 4,
        val jumpWeight: Int = 2,
        val climbWeight: Int = 3,
        val flyWeight: Int = 2,
        val speedScale: Float = 1f,
        val dwellScale: Double = 1.0,
    ) {
        init {
            val weights = listOf(idleWeight, walkWeight, jumpWeight, climbWeight, flyWeight)
            require(weights.all { it >= 0 } && weights.sumOf { it.toLong() } in 1..Int.MAX_VALUE.toLong())
            require(speedScale.isFinite() && speedScale in 0.25f..2f)
            require(dwellScale.isFinite() && dwellScale in 0.1..10.0)
        }
    }

    var x = 0f; private set
    var y = 0f; private set
    var vx = 0f; private set
    var vy = 0f; private set
    var facing = 1f; private set
    var mode = "idle"; private set
    var squash = 0f; private set
    var grounded = false; private set
    /** Fraction of the current stride. Physics owns it so skipped display frames lose no travel. */
    var gaitPhase = 0.0; private set
    private var bodySize = 80f
    private var brakingWalk = false
    private var right = 0f
    private var floor = 0f
    private var elapsed = 0.0
    private var remainder = 0.0
    private var decisionAt = 1.4
    private var direction = 1f
    private var walkSpeed = 38f
    private var flightSpeed = 70f
    private var flightHeight = 0f
    private var flightTurnAt = 0.0
    private var allowBounce = true
    private var facingCandidate = 1f
    private var facingTime = 0f
    private var climbDirection = -1f
    private var climbSpeed = 34f
    private var ceilingSpeed = 28f
    private var attachedLeft = true
    private var attachmentPaused = false
    private var playAffinity = 0
    // A climbing intention is represented by ordinary walking until the wall is reached.
    private var approachingWall = false

    val resting: Boolean get() = grounded && mode == "idle" && abs(vx) < 0.5f && squash < 0.001f
    val secondsUntilDecision: Double get() = (decisionAt - elapsed).coerceAtLeast(0.0)
    val ascendingWall: Boolean get() = mode == "climb" && climbDirection < 0f
    // A decision to rest comes before the body has actually finished braking.
    val walkingStride: Boolean get() = grounded && (mode == "walk" || (mode == "idle" && brakingWalk && abs(vx) >= 0.5f))
    val pullingUpWall: Boolean get() = ascendingWall && (!attachmentPaused || vy < -1f)

    /** Set a small bias for future autonomous ground choices, without changing current motion. */
    fun setPlayAffinity(affinity: Int) {
        val max = PetInteractionLearning.MAX_PLAY_AFFINITY
        playAffinity = affinity.coerceIn(-max, max)
    }

    fun setBounds(maxX: Float, maxY: Float, sizeDp: Float = bodySize) {
        if (sizeDp.isFinite() && sizeDp >= 1f) bodySize = sizeDp
        val oldRight = right
        right = finite(maxX).coerceAtLeast(0f)
        floor = finite(maxY).coerceAtLeast(0f)
        if (mode == "climb" && oldRight != right) x = if (attachedLeft) 0f else right
        x = x.coerceIn(0f, right)
        y = y.coerceIn(0f, floor)
        flightHeight = flightHeight.coerceIn(0f, floor)
        if ((mode == "climb" || mode == "ceiling" || approachingWall) && (right == 0f || floor == 0f)) {
            mode = "idle"; vx = 0f; vy = 0f
            approachingWall = false
            schedule(0.7, 1.4)
        }
        grounded = y >= floor && vy >= 0f && mode !in ATTACHED_OR_FLYING
        if (right == 0f) vx = 0f
        if (floor == 0f) { vy = 0f; grounded = true }
        if (!grounded && mode !in ATTACHED_OR_FLYING && mode != "jump") {
            mode = "jump"
            approachingWall = false
            decisionAt = NO_DECISION
        } else if (grounded && mode == "jump") {
            mode = "idle"
            schedule(0.65, 2.0)
        }
        if (!walkingStride && !ascendingWall) gaitPhase = 0.0
        if (!grounded) brakingWalk = false
    }

    fun place(newX: Float, newY: Float) {
        brakingWalk = false
        gaitPhase = 0.0
        x = finite(newX).coerceIn(0f, right)
        y = finite(newY).coerceIn(0f, floor)
        vx = 0f; vy = 0f
        grounded = y >= floor
        mode = "idle"
        squash = 0f
        remainder = 0.0
        approachingWall = false
        attachmentPaused = false
        decisionAt = elapsed + 1.4 * config.dwellScale
    }

    /** Pause freezes both decisions and integration; resuming never consumes paused time. */
    fun pause() { remainder = 0.0 }

    fun release(rawVx: Float, rawVy: Float, cancelled: Boolean = false) {
        brakingWalk = false
        gaitPhase = 0.0
        vx = if (cancelled) 0f else (finite(rawVx) * 0.28f).coerceIn(-260f, 260f)
        vy = if (cancelled) 0f else (finite(rawVy) * 0.28f).coerceIn(-360f, 360f)
        grounded = y >= floor && vy >= 0f
        if (grounded) vy = 0f
        mode = if (grounded) "idle" else "jump"
        approachingWall = false
        allowBounce = true
        decisionAt = if (grounded) elapsed + 1.8 else NO_DECISION
        pause()
    }

    /** Opt in after a drag release; ordinary releases keep their ballistic wall response. */
    fun attachToNearbyEdge(distance: Float = 16f): Boolean {
        if (!distance.isFinite() || distance < 0f || right <= 0f || floor <= 0f) return false
        // Prefer the ceiling at a corner. A deliberate throw away from that edge stays airborne.
        if (y <= distance) {
            if (vy > DETACH_SPEED) return false
            y = 0f
            attachedLeft = x <= right / 2f
            beginCeiling()
            schedule(2.0, 5.0)
        } else {
            val left = x <= right - x
            if ((if (left) x else right - x) > distance) return false
            if ((if (left) vx else -vx) > DETACH_SPEED) return false
            attachedLeft = left
            x = if (left) 0f else right
            beginClimb(-1f)
        }
        squash = 0f
        pause()
        return true
    }

    /** Explicit play may launch; autonomous jumps are only ever chosen on the ground. */
    fun play() {
        brakingWalk = false
        gaitPhase = 0.0
        mode = "jump"
        vy = -340f
        vx = (vx + facing * 65f).coerceIn(-260f, 260f)
        grounded = false
        approachingWall = false
        allowBounce = true
        decisionAt = NO_DECISION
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

    /** One deadline per natural rest. Only credit visible rest, never catch up
     * multiple decisions after a stalled callback or start a move on pause. */
    fun wakeResting(seconds: Double, allowDecision: Boolean = true) {
        if (!resting || seconds <= 0.0 || !seconds.isFinite()) return
        elapsed += minOf(seconds, secondsUntilDecision)
        if (allowDecision && elapsed >= decisionAt) decide()
    }

    private fun schedule(min: Double, max: Double) {
        decisionAt = elapsed + random.nextDouble(min, max) * config.dwellScale
    }

    private fun speed(min: Double, max: Double) = random.nextDouble(min, max).toFloat() * config.speedScale

    private fun decide() {
        if (mode == "climb") {
            if (attachmentPaused) attachmentPaused = false
            else when (random.nextInt(12)) {
                0 -> { drop(); return }
                1, 2, 3 -> attachmentPaused = true
            }
            climbSpeed = speed(25.0, 58.0)
            schedule(if (attachmentPaused) 0.5 else 2.0, if (attachmentPaused) 1.8 else 5.0)
            return
        }
        if (mode == "ceiling") {
            when (random.nextInt(8)) {
                0 -> { drop(); return }
                1, 2 -> attachmentPaused = true
                else -> {
                    attachmentPaused = false
                    if (random.nextBoolean()) direction = -direction
                }
            }
            ceilingSpeed = speed(18.0, 44.0)
            schedule(if (attachmentPaused) 0.7 else 1.8, if (attachmentPaused) 2.5 else 4.5)
            return
        }
        if (!grounded) {
            // Ballistic motion runs through landing; flight has one explicit end time.
            if (mode == "fly") drop() else decisionAt = NO_DECISION
            return
        }
        approachingWall = false
        direction = if (random.nextBoolean()) 1f else -1f
        val pick = random.nextInt(config.idleWeight + config.walkWeight + config.jumpWeight + config.climbWeight + config.flyWeight)
        // Exchange just one ticket between idle and jump; never enable or suppress a behavior.
        val adjustment = when {
            playAffinity > 0 && config.idleWeight > 1 && config.jumpWeight > 0 -> playAffinity
            playAffinity < 0 && config.jumpWeight > 1 && config.idleWeight > 0 -> playAffinity
            else -> 0
        }
        val idleEnd = config.idleWeight - adjustment
        val walkEnd = idleEnd + config.walkWeight
        val jumpEnd = walkEnd + (config.jumpWeight + adjustment)
        val climbEnd = jumpEnd + config.climbWeight
        val wasWalking = walkingStride
        mode = when {
            pick < idleEnd -> "idle"
            pick < walkEnd -> "walk"
            pick < jumpEnd -> "jump"
            pick < climbEnd -> "climb"
            else -> "fly"
        }
        brakingWalk = wasWalking && mode == "idle"
        walkSpeed = speed(24.0, 64.0)
        schedule(1.2, 4.8)
        when (mode) {
            "idle" -> schedule(0.9, 5.5)
            "jump" -> {
                vy = -speed(240.0, 370.0)
                vx = direction * speed(30.0, 115.0)
                grounded = false; allowBounce = true
                decisionAt = NO_DECISION
            }
            "fly" -> if (floor > 0f) {
                flightHeight = (y - minOf(speed(65.0, 170.0), floor * 0.45f)).coerceIn(0f, floor)
                flightSpeed = speed(40.0, 95.0)
                flightTurnAt = elapsed + random.nextDouble(0.8, 2.0) * config.dwellScale
                grounded = false
                allowBounce = true
                schedule(2.4, 6.5)
            } else mode = "idle"
            "climb" -> {
                mode = "walk"
                if (right > 0f && floor > 0f) {
                    attachedLeft = if (random.nextInt(4) == 0) random.nextBoolean() else x <= right / 2f
                    direction = if (attachedLeft) -1f else 1f
                    approachingWall = true
                    // The trip to a wall is continuous even when it outlasts an ordinary walk.
                    decisionAt = NO_DECISION
                    if (x == (if (attachedLeft) 0f else right)) beginClimb(-1f)
                }
            }
        }
    }

    private fun beginClimb(verticalDirection: Float) {
        gaitPhase = 0.0
        mode = "climb"
        approachingWall = false
        climbDirection = verticalDirection
        climbSpeed = speed(25.0, 58.0)
        attachmentPaused = false
        vx = 0f; vy = 0f
        facing = if (attachedLeft) 1f else -1f
        grounded = false
        schedule(2.0, 5.0)
    }

    private fun beginCeiling() {
        gaitPhase = 0.0
        mode = "ceiling"
        approachingWall = false
        direction = if (attachedLeft) 1f else -1f
        vx = 0f; vy = 0f
        attachmentPaused = random.nextInt(3) == 0
        ceilingSpeed = speed(18.0, 44.0)
        grounded = false
        schedule(0.8, 3.0)
    }

    private fun drop() {
        mode = "jump"
        approachingWall = false
        attachmentPaused = false
        allowBounce = true
        vy = maxOf(vy, 0f)
        grounded = false
        decisionAt = NO_DECISION
    }

    private fun integrate(dt: Float) {
        elapsed += STEP
        if (elapsed >= decisionAt) decide()
        val startX = x
        val startY = y
        val startMode = mode
        val attached = mode == "climb" || mode == "ceiling"
        when {
            mode == "climb" -> {
                vx = 0f
                val target = if (attachmentPaused) 0f else climbDirection * climbSpeed
                vy += (target - vy) * (1f - exp(-4f * dt))
                y += vy * dt
                if (y <= 0f) { y = 0f; beginCeiling() }
                else if (y >= floor) {
                    y = floor; vy = 0f; grounded = true; mode = "idle"
                    schedule(0.7, 2.2)
                }
            }
            mode == "ceiling" -> {
                vy = 0f
                val target = if (attachmentPaused) 0f else direction * ceilingSpeed
                vx = approach(vx, target, 100f * dt)
                x += vx * dt
                if (x < 0f || x > right) {
                    attachedLeft = x < 0f
                    x = x.coerceIn(0f, right)
                    if (random.nextInt(4) == 0) drop() else beginClimb(1f)
                }
            }
            mode == "fly" && floor > 0f -> {
                if (elapsed >= flightTurnAt) {
                    if (random.nextBoolean()) direction = -direction
                    flightHeight = (flightHeight + speed(-55.0, 55.0)).coerceIn(0f, floor)
                    flightTurnAt = elapsed + random.nextDouble(0.8, 2.0) * config.dwellScale
                }
                val targetY = flightHeight + sin(elapsed * 2.6).toFloat() * minOf(9f, floor * 0.08f)
                val desiredVy = ((targetY - y) * 2.2f).coerceIn(-95f, 95f)
                vy += (desiredVy - vy) * (1f - exp(-3.5f * dt))
                val desiredVx = direction * (flightSpeed + 7f * sin(elapsed * 1.7).toFloat())
                vx += (desiredVx - vx) * (1f - exp(-2.8f * dt))
            }
            else -> {
                val target = if (grounded && mode == "walk") direction * walkSpeed else 0f
                if (grounded) vx = approach(vx, target, (if (mode == "walk") 130f else 170f) * dt)
                else { vx *= exp(-0.65f * dt); vy += 720f * dt }
            }
        }
        if (!attached) { x += vx * dt; y += vy * dt }
        if (right <= 0f) { x = 0f; vx = 0f }
        else if (x < 0f || x > right) {
            val hitLeft = x < 0f
            x = if (hitLeft) 0f else right
            if (mode == "walk" && grounded && floor > 0f) {
                attachedLeft = hitLeft
                beginClimb(-1f)
            } else {
                if ((hitLeft && vx < 0f) || (!hitLeft && vx > 0f)) vx = -vx * 0.38f
                direction = if (hitLeft) 1f else -1f
            }
        }
        if (y < 0f) { y = 0f; if (vy < 0f) vy = -vy * 0.25f }
        if (mode == "climb" || mode == "ceiling") grounded = false
        else if (y >= floor) {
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
                    if (mode == "jump" || decisionAt == NO_DECISION) { mode = "idle"; schedule(0.65, 2.0) }
                }
            } else if (floor == 0f || mode != "fly") { vy = 0f; grounded = true }
        } else grounded = false
        // Count only travel along the active surface, never a snap, throw or resize.
        // At 80 dp these distances reproduce the bundled cadence near 42 dp/s.
        gaitPhase = when {
            startMode != mode -> 0.0
            walkingStride -> (gaitPhase + abs(x - startX) / (bodySize * 0.84)) % 1.0
            pullingUpWall -> (gaitPhase + maxOf(0f, startY - y) / (bodySize * 0.35)) % 1.0
            ascendingWall -> gaitPhase // Hold the stride through a deliberate grip.
            else -> 0.0
        }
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

    private fun finite(value: Float) = if (value.isFinite()) value else 0f

    companion object {
        private const val STEP = 1.0 / 240.0
        private const val DETACH_SPEED = 120f
        private const val NO_DECISION = Double.MAX_VALUE
        private val ATTACHED_OR_FLYING = setOf("climb", "ceiling", "fly")
    }
}
