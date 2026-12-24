package com.longu.ll

/** Short, sprite-only poses. Window position and the physics state are never part of a reaction. */
internal class PetTaskReaction {
    private enum class Pose { Neutral, Attentive, Success, Failure }

    private var pose = Pose.Neutral
    private var beganAt = 0L
    private var initialScaleY = 1f
    private var initialLift = 0f
    var scaleY = 1f; private set
    var lift = 0f; private set // fraction of sprite height; always fits inside the window
    var animating = false; private set

    /** A terminal event can start once, only if the pet is available at the moment it arrives. */
    fun onStatus(status: String?, now: Long, available: Boolean) {
        if (status == "running") return // Running can wait for a natural rest; terminal events cannot.
        pose = if (!available) Pose.Neutral else when (status) {
            "succeeded" -> Pose.Success
            "failed" -> Pose.Failure
            else -> Pose.Neutral
        }
        beganAt = now
        initialScaleY = scaleY
        initialLift = lift
    }

    /** Returns true only when a render property actually changes. Stable poses don't need frames. */
    fun update(now: Long, running: Boolean, available: Boolean): Boolean {
        if (!available) pose = Pose.Neutral
        else if (running && pose != Pose.Attentive) {
            pose = Pose.Attentive
            beganAt = now
            initialScaleY = scaleY
            initialLift = lift
        } else if (!running && pose == Pose.Attentive) pose = Pose.Neutral

        val elapsed = (now - beganAt).coerceAtLeast(0L).toFloat()
        var nextScaleY = 1f
        var nextLift = 0f
        animating = false
        when (pose) {
            Pose.Neutral -> Unit
            Pose.Attentive -> {
                val t = (elapsed / 300f).coerceAtMost(1f)
                val settled = ease(t)
                nextScaleY = initialScaleY + (0.965f - initialScaleY) * settled - 0.04f * arc(t)
                nextLift = initialLift * (1f - settled)
                animating = t < 1f
            }
            Pose.Success -> when {
                // A short anticipation, a contained hop, then a softer landing.
                elapsed < 75f -> {
                    val t = ease(elapsed / 75f)
                    nextScaleY = initialScaleY + (0.90f - initialScaleY) * t
                    nextLift = initialLift * (1f - t)
                    animating = true
                }
                elapsed < 315f -> {
                    val t = (elapsed - 75f) / 240f
                    val hop = arc(t)
                    nextScaleY -= 0.10f + 0.015f * hop
                    nextLift = 0.10f * hop
                    animating = true
                }
                elapsed < 440f -> { nextScaleY -= 0.10f * (1f - ease((elapsed - 315f) / 125f)); animating = true }
                else -> pose = Pose.Neutral
            }
            Pose.Failure -> if (elapsed < 300f) {
                val t = elapsed / 300f
                val remaining = 1f - ease(t)
                nextScaleY -= (1f - initialScaleY) * remaining + 0.085f * arc(t) * (1.5f - t)
                nextScaleY = maxOf(nextScaleY, minOf(initialScaleY, 0.90f))
                nextLift = initialLift * remaining
                animating = true
            } else pose = Pose.Neutral
        }
        val changed = scaleY != nextScaleY || lift != nextLift
        scaleY = nextScaleY
        lift = nextLift
        return changed
    }

    private fun ease(t: Float) = t * t * (3f - 2f * t)
    private fun arc(t: Float) = 4f * t * (1f - t)
}
