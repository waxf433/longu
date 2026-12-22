package com.longu.ll

/** Pure frame indexing: keys are opaque identities, never paths supplied by a caller. */
internal object PetPackPreviewPlan {
    const val MAX_FRAMES = 64
    const val MAX_SIDE = 96
    const val MAX_IMAGE_BYTES = 64 * 1024
    const val MAX_TOTAL_BYTES = 2 * 1024 * 1024
    // Reserving an equal share keeps every selected frame, even for noisy PNG images.
    const val IMAGE_BUDGET_BYTES = MAX_TOTAL_BYTES / MAX_FRAMES

    data class Frame(val key: String, val durationMs: Int)
    data class IndexedFrame(val image: Int, val durationMs: Int)
    data class Plan(val imageKeys: List<String>, val frames: List<IndexedFrame>,
                    val totalFrames: Int, val truncated: Boolean)

    fun action(requested: String, available: Set<String>): String {
        require(requested in PetPackRules.actions) { "Unknown pet preview action" }
        val selected = if (requested in available) requested else "idle"
        require(selected in available) { "idle animation is required" }
        return selected
    }

    fun build(frames: List<Frame>): Plan {
        require(frames.isNotEmpty()) { "Preview animation must have frames" }
        val images = linkedMapOf<String, Int>()
        val selected = frames.take(MAX_FRAMES).map { frame ->
            require(frame.key.isNotEmpty()) { "Preview image key is required" }
            require(frame.durationMs in 1..60000) { "Invalid preview frame duration" }
            IndexedFrame(images.getOrPut(frame.key) { images.size }, frame.durationMs)
        }
        return Plan(images.keys.toList(), selected, frames.size, frames.size > selected.size)
    }
}
