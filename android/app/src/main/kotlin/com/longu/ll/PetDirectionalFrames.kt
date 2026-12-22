package com.longu.ll

/** Pure directional variants and shared geometry, planned before any normalized image is written. */
internal object PetDirectionalFrames {
    data class Variant(val path: String, val source: PetFrameLayout.Source, val mirror: Boolean)
    data class Pairing(val right: Variant, val left: Variant? = null)
    data class Result(
        val animations: Map<String, List<Pairing>>,
        val variants: List<Variant>,
        val layout: PetFrameLayout.Canvas)

    fun plan(animations: Map<String, List<PetPackShimeji.Frame>>, dimensions: (String) -> Pair<Int, Int>): Result {
        val sizes = mutableMapOf<String, Pair<Int, Int>>()
        val variants = linkedSetOf<Variant>()
        fun source(path: String, anchor: PetFrameLayout.Anchor?): PetFrameLayout.Source {
            val (width, height) = sizes.getOrPut(path) { dimensions(path) }
            return PetFrameLayout.Source(width, height, anchor)
        }
        fun variant(path: String, source: PetFrameLayout.Source, mirror: Boolean): Variant {
            val value = Variant(path, source, mirror)
            variants.add(value)
            require(variants.size <= 256) { "Shimeji exceeds 256 directional frame variants" }
            return value
        }
        val paired = animations.mapValues { (_, frames) -> frames.map { frame ->
            val leftSource = source(frame.path, frame.anchor)
            if (frame.rightPath == null) {
                // Preserve the original mirrored Image as the right-facing baseline.
                Pairing(variant(frame.path, leftSource, true))
            } else {
                val rightSource = source(frame.rightPath, null)
                val leftAnchor = leftSource.effectiveAnchor
                val rightAnchor = PetFrameLayout.Anchor(rightSource.width - leftAnchor.x, leftAnchor.y)
                Pairing(
                    variant(frame.rightPath, rightSource.copy(anchor = rightAnchor), false),
                    // Runtime scaleX=-1 restores this pre-mirrored Image to its original facing.
                    variant(frame.path, leftSource, true))
            }
        } }
        return Result(paired, variants.toList(), PetFrameLayout.plan(variants.map { it.source }))
    }
}
