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
}
