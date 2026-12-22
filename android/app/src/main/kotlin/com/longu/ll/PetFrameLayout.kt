package com.longu.ll

import kotlin.math.max

/** Pure shared-canvas geometry; every pose uses the same scale and anchor. */
internal object PetFrameLayout {
    data class Anchor(val x: Int, val y: Int)
    data class Source(val width: Int, val height: Int, val anchor: Anchor? = null) {
        init {
            require(width in 1..32768 && height in 1..32768) { "Invalid frame dimensions" }
            // A right-facing source derives x = rightWidth - leftAnchor.x, up to 65536.
            // User-provided XML anchors retain their stricter bounds in the parser.
            anchor?.let { require(it.x in -65536..65536 && it.y in -65536..65536) { "ImageAnchor exceeds limits" } }
        }
        val effectiveAnchor get() = anchor ?: Anchor(width / 2, height)
    }
    data class Placement(val left: Float, val top: Float, val width: Float, val height: Float)
    data class Canvas(val size: Int, val scale: Float, val anchorX: Float, val anchorY: Float) {
        fun place(source: Source): Placement {
            val anchor = source.effectiveAnchor
            return Placement(anchorX - anchor.x * scale, anchorY - anchor.y * scale,
                source.width * scale, source.height * scale)
        }
    }

    fun decodeSample(width: Int, height: Int): Int {
        require(width in 1..32768 && height in 1..32768)
        var sample = 1
        while ((width + sample - 1) / sample > 512 || (height + sample - 1) / sample > 512) sample *= 2
        return sample
    }

    fun plan(sources: Collection<Source>, size: Int = 512): Canvas {
        require(sources.isNotEmpty() && sources.size <= 256) { "Expected 1..256 frame variants" }
        require(size in 1..512)
        var radius = 0
        var above = 0
        var below = 0
        for (source in sources) {
            val anchor = source.effectiveAnchor
            // Symmetry leaves the runtime's horizontal flip centered on the same anchor.
            radius = max(radius, max(kotlin.math.abs(anchor.x), kotlin.math.abs(source.width - anchor.x)))
            above = max(above, anchor.y)
            below = max(below, source.height - anchor.y)
        }
        val width = max(1, radius * 2)
        val height = max(1, above + below)
        val scale = size.toFloat() / max(width, height)
        // Keep the image union on the window's lower edge, matching the overlay's feet pivot.
        return Canvas(size, scale, size / 2f, size - below * scale)
    }
}
