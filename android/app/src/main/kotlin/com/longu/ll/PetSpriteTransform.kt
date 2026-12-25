package com.longu.ll

/** Both pivots must be explicit: setting only pivotY disables Android's automatic center pivotX. */
internal object PetSpriteTransform {
    data class Value(val pivotX: Float, val pivotY: Float, val scaleX: Float, val scaleY: Float)

    fun of(width: Int, height: Int, facing: Float, squash: Float): Value = Value(
        pivotX = width.coerceAtLeast(0) / 2f,
        pivotY = height.coerceAtLeast(0).toFloat(),
        scaleX = if (facing < 0f) -1f else 1f,
        scaleY = 1f - (if (squash.isFinite()) squash.coerceIn(0f, 0.5f) else 0f),
    )

    /** Resolve overrides shared by both renderers before the task/locomotion fallback. */
    fun priorityAction(
        dragging: Boolean, interaction: String?, paused: Boolean, attachment: String?, falling: Boolean,
    ): String? = when {
        dragging -> "drag"
        interaction != null -> interaction
        // Physics retains the velocity and attachment needed to resume, not a live action.
        paused -> "idle"
        attachment != null -> attachment
        falling -> "fall"
        else -> null
    }

    fun attachmentAction(mode: String, hasWallClimb: Boolean, ascending: Boolean, pulling: Boolean): String? =
        when {
            mode == "ceiling" -> "climb"
            mode != "climb" -> null
            !hasWallClimb || !ascending -> "climb"
            pulling -> "wallclimb"
            else -> "wallgrip"
        }

    // The engine preserves an inward-facing legacy pose on both walls. The bespoke
    // reaching artwork must point outward, at the actual attached edge instead.
    fun facingForAction(facing: Float, action: String): Float =
        if (action == "wallclimb" || action == "wallgrip") -facing else facing

    // Both renderers consume the same frozen phase on a grip. Imported tracks
    // and actions that override locomotion must keep their authored time base.
    fun gaitForAction(action: String, builtin: Boolean, motion: PetMotionEngine): Double =
        if (builtin && (action == "walk" || action == "wallclimb" || action == "wallgrip"))
            motion.gaitPhase else -1.0

    fun meshYaw(action: String, motion: PetMotionEngine): Double = when (action) {
        "walk", "fly" -> motion.facing * 56.0
        "wallclimb", "wallgrip" -> facingForAction(motion.facing, action) * 85.0
        "climb" -> if (motion.mode == "ceiling") 180.0 else -motion.facing * 85.0
        "jump", "fall" -> motion.vx.toDouble().coerceIn(-48.0, 48.0)
        "drag" -> motion.facing * 18.0
        else -> 0.0
    }
}
