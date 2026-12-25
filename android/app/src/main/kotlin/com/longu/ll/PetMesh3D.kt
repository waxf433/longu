package com.longu.ll

import java.lang.ref.WeakReference
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/** Unscaled ARGB source. Pixel coordinates in the model refer to the bundled MIT drawings. */
internal class PetTexture(val width: Int, val height: Int, pixels: IntArray) {
    init {
        require(width in 1..512 && height in 1..512 && pixels.size == width * height)
    }

    // Bleed colour into transparent margins once. A seam on a closed mesh must
    // not punch a hole in the model or show the opposite side through the face.
    internal val texels = pixels.copyOf().also { data ->
        for (y in 0 until height) {
            val row = y * width
            var previous = -1
            for (x in 0 until width) {
                if (data[row + x] ushr 24 < 128) continue
                for (i in previous + 1 until x) {
                    data[row + i] = data[row + if (previous >= 0 && i - previous < x - i) previous else x]
                }
                previous = x
            }
            val fill = if (previous < 0) 0xff52629e.toInt() else data[row + previous]
            for (i in previous + 1 until width) data[row + i] = fill
        }
    }
}

/** Share the three read-only drawings, never the mutable pose or raster. The
 * cache does not pin their pixels once both preview and overlay stop using them. */
internal class PetTextureBank {
    private val drawings = mutableMapOf<String, WeakReference<PetTexture>>()

    fun newMesh(load: (String) -> PetTexture): PetMesh3D {
        fun get(name: String) = synchronized(drawings) {
            drawings[name]?.get() ?: load(name).also { drawings[name] = WeakReference(it) }
        }
        return PetMesh3D(get("front"), get("side"), get("back"))
    }
}

/** A small perspective, opaque textured-triangle renderer. Camera looks down -Z;
 * screen Y goes down. All storage belongs to one render thread and is reused. */
internal class PetRaster3D {
    class Vertex {
        var x = 0f; var y = 0f
        var q = 0f; var uq = 0f; var vq = 0f
        var light = 1f

        fun set(px: Float, py: Float, inverseZ: Float, u: Float, v: Float, shade: Float) {
            x = px; y = py; q = inverseZ; uq = u * q; vq = v * q; light = shade
        }
    }

    var pixels = IntArray(0); private set
    private var depth = FloatArray(0)
    private var size = 0

    fun clear(side: Int) {
        require(side in 64..384)
        if (size != side) {
            size = side
            pixels = IntArray(side * side)
            depth = FloatArray(side * side)
        } else {
            pixels.fill(0)
            depth.fill(0f)
        }
    }

    fun triangle(a: Vertex, b: Vertex, c: Vertex, tex: PetTexture) {
        val bx = b.x - a.x; val by = b.y - a.y
        val cx = c.x - a.x; val cy = c.y - a.y
        val area = bx * cy - by * cx
        if (area <= 0.00001f) return // clockwise in screen space; cull the back faces
        val x0 = max(0, ceil(min(a.x, min(b.x, c.x)) - 0.5f).toInt())
        val x1 = min(size - 1, floor(max(a.x, max(b.x, c.x)) - 0.5f).toInt())
        val y0 = max(0, ceil(min(a.y, min(b.y, c.y)) - 0.5f).toInt())
        val y1 = min(size - 1, floor(max(a.y, max(b.y, c.y)) - 0.5f).toInt())
        if (x0 > x1 || y0 > y1) return
        val inv = 1f / area
        val dx = x0 + 0.5f - a.x
        for (y in y0..y1) {
            val dy = y + 0.5f - a.y
            var eb = dx * cy - dy * cx
            var ec = dy * bx - dx * by
            var offset = y * size + x0
            for (x in x0..x1) {
                if (eb >= -0.0005f && ec >= -0.0005f && eb + ec <= area + 0.0005f) {
                    val wb = eb * inv; val wc = ec * inv; val wa = 1f - wb - wc
                    val q = wa * a.q + wb * b.q + wc * c.q
                    if (q > depth[offset]) {
                        val z = 1f / q
                        val u = ((wa * a.uq + wb * b.uq + wc * c.uq) * z).toInt().coerceIn(0, tex.width - 1)
                        val v = ((wa * a.vq + wb * b.vq + wc * c.vq) * z).toInt().coerceIn(0, tex.height - 1)
                        val rgb = tex.texels[v * tex.width + u]
                        val light = wa * a.light + wb * b.light + wc * c.light
                        val r = min(255, (((rgb shr 16) and 255) * light).toInt())
                        val g = min(255, (((rgb shr 8) and 255) * light).toInt())
                        val blue = min(255, ((rgb and 255) * light).toInt())
                        pixels[offset] = (255 shl 24) or (r shl 16) or (g shl 8) or blue
                        depth[offset] = q
                    }
                }
                eb += cy; ec -= by; offset++
            }
        }
    }

    /** Ink is applied after visibility, never written back to the depth buffer. */
    fun outline() {
        for (i in size until pixels.size - size) {
            if (depth[i] == 0f && (depth[i - 1] > 0f || depth[i + 1] > 0f ||
                    depth[i - size] > 0f || depth[i + size] > 0f)) pixels[i] = 0xc52a2b52.toInt()
        }
    }
}

/** Rigid parts pivot in character space, then rotate together in camera space.
 * Position and normal share the same orthogonal basis. No per-frame matrix objects. */
private class PetJoint(private val x: Double, private val y: Double, private val z: Double) {
    var xx = 1.0; var xy = 0.0; var xz = 0.0
    var yx = 0.0; var yy = 1.0; var yz = 0.0
    var zx = 0.0; var zy = 0.0; var zz = 1.0
    var tx = 0.0; var ty = 0.0; var tz = 0.0

    fun pose(roll: Double = 0.0, pitch: Double = 0.0, yaw: Double = 0.0, lift: Double = 0.0) {
        val cr = cos(roll); val sr = sin(roll); val cp = cos(pitch); val sp = sin(pitch)
        val cy = cos(yaw); val sy = sin(yaw)
        xx = cy * cr + sy * sp * sr; xy = -cy * sr + sy * sp * cr; xz = sy * cp
        yx = cp * sr; yy = cp * cr; yz = -sp
        zx = -sy * cr + cy * sp * sr; zy = sy * sr + cy * sp * cr; zz = cy * cp
        tx = x - xx * x - xy * y - xz * z
        ty = y - yx * x - yy * y - yz * z - lift
        tz = z - zx * x - zy * y - zz * z
    }
}

/** Hand-profiled Dafeiyu test rig from front.png, side.png (faces left) and back.png.
 * Each band has a true cross section in X/Z, not a view-selected image plane.
 * Coordinates use the drawings' 306-unit height, with +Z towards the face. */
internal class PetMesh3D(private val front: PetTexture, private val side: PetTexture, private val back: PetTexture) {
    private class Ring(val y: Int, val width: Int, val near: Int, val far: Int, val x: Int = 0,
                       val textureY: Int = y, val textureX: Int = x, val textureWidth: Int = width)
    private class Point(val joint: PetJoint, val x: Double, val y: Double, val z: Double,
                        val nx: Double, val ny: Double, val nz: Double, val u: Float, val v: Float) {
        val projected = PetRaster3D.Vertex()
    }
    private class Face(val a: PetRaster3D.Vertex, val b: PetRaster3D.Vertex,
                       val c: PetRaster3D.Vertex, val texture: PetTexture)
    private val vertices = ArrayList<Point>()
    private val faces = ArrayList<Face>()
    private val buffer = PetRaster3D()
    private val torso = PetJoint(0.0, 243.0, 0.0)
    private val head = PetJoint(0.0, 162.0, 0.0)
    private val hair = PetJoint(0.0, 138.0, -42.0)
    private val arms = Array(2) { PetJoint(if (it == 0) -36.0 else 36.0, 186.0, 19.0) }
    private val legs = Array(2) { PetJoint(if (it == 0) -18.0 else 18.0, 267.0, 4.0) }
    val triangleCount get() = faces.size

    init {
        require(front.width == 229 && side.width == 200 && back.width == 228)
        require(front.height == 306 && side.height == 306 && back.height == 306)
        // Fringe, cheeks and crown. The three UV panels meet on the hair, outside the eyes.
        solid(head, 32, true,
            Ring(16, 0, 3, 3, textureY = 23), Ring(21, 27, 24, -26, textureY = 26),
            Ring(32, 49, 48, -51), Ring(46, 66, 66, -66), Ring(65, 79, 80, -79),
            Ring(84, 87, 90, -86), Ring(105, 91, 92, -89), Ring(120, 90, 90, -88),
            Ring(134, 87, 79, -87), Ring(144, 83, 77, -83), Ring(156, 78, 73, -79),
            Ring(164, 67, 62, -70), Ring(170, 47, 45, -55), Ring(175, 0, 6, 6, textureY = 169))
        // The skirt projects in front of the long hair. Its hem has thickness from below.
        solid(torso, 24, true,
            Ring(152, 0, 8, 8), Ring(166, 26, 36, -22), Ring(183, 36, 46, -29),
            Ring(206, 39, 53, -36), Ring(222, 45, 60, -42), Ring(240, 54, 68, -48),
            Ring(254, 65, 75, -55), Ring(268, 72, 79, -61), Ring(276, 66, 70, -54),
            Ring(282, 45, 53, -37), Ring(285, 0, 5, 5, textureY = 278))
        solid(hair, 28, true,
            Ring(95, 0, -32, -32), Ring(124, 78, 3, -82), Ring(152, 84, 1, -88),
            Ring(177, 90, -1, -92), Ring(203, 96, -6, -96), Ring(221, 100, -8, -96),
            Ring(240, 98, -12, -84), Ring(251, 84, -20, -82), Ring(261, 63, -28, -73),
            Ring(266, 0, -51, -51, textureY = 254))
        for (i in 0..1) {
            val sign = i * 2 - 1
            // Separate sleeves, hands, stockings and fins keep a visible side profile in rotation.
            solid(arms[i], 12, false,
                Ring(176, 0, 18, 18, sign * 34), Ring(186, 11, 35, 3, sign * 35),
                Ring(201, 14, 40, 4, sign * 40), Ring(215, 14, 42, 9, sign * 48),
                Ring(224, 13, 44, 13, sign * 53), Ring(229, 10, 44, 21, sign * 57),
                Ring(235, 8, 44, 26, sign * 59, textureY = 231),
                Ring(239, 0, 36, 36, sign * 59, textureY = 234))
            solid(legs[i], 12, false,
                Ring(261, 0, 2, 2, sign * 18), Ring(276, 13, 19, -12, sign * 18),
                Ring(291, 12, 21, -10, sign * 18), Ring(297, 13, 30, -8, sign * 18),
                Ring(302, 11, 31, -5, sign * 18), Ring(305, 0, 12, 12, sign * 18, textureY = 302))
            solid(head, 12, false,
                Ring(114, 0, 1, 1, 78 * sign), Ring(122, 12, 12, -11, 84 * sign),
                Ring(130, 20, 15, -15, 91 * sign), Ring(136, 19, 14, -12, 94 * sign),
                Ring(142, 12, 10, -9, 91 * sign), Ring(146, 0, 2, 2, 87 * sign))
        }
        // Curved tuft above the head. Two overlapping tapered volumes form its arch.
        solid(head, 8, false, Ring(1, 0, 32, 32, -20, 1), Ring(4, 8, 36, 28, -27, 4),
            Ring(11, 5, 40, 30, -42), Ring(22, 3, 42, 35, -51), Ring(40, 1, 42, 40, -51))
        solid(head, 8, false, Ring(1, 0, 32, 32, -22), Ring(4, 9, 37, 28, -16),
            Ring(10, 4, 40, 32, -6), Ring(25, 3, 41, 34, -4), Ring(36, 0, 35, 35, -3))
    }

    /** Split only at UV seams; all shared positions use the same angle and joint. */
    private fun solid(joint: PetJoint, slices: Int, lateral: Boolean, vararg rings: Ring) {
        var previousTexture: PetTexture? = null
        var left = 0
        for (s in 0 until slices) {
            val middle = 2 * PI * (s + 0.5) / slices
            val texture = when {
                lateral && abs(sin(middle)) > 0.92 -> side
                cos(middle) < 0.0 -> back
                else -> front
            }
            fun column(k: Int): Int {
                val start = vertices.size
                val angle = 2 * PI * (k % slices) / slices
                val sn = sin(angle); val cs = cos(angle)
                for (i in rings.indices) {
                    val r = rings[i]
                    val x = r.x + sn * r.width
                    val z = (r.near + r.far + cs * (r.near - r.far)) * 0.5
                    val before = rings[max(0, i - 1)]; val after = rings[min(rings.lastIndex, i + 1)]
                    val slope = (before.width - after.width).toDouble() / (after.y - before.y)
                    val norm = 1.0 / sqrt(1.0 + slope * slope)
                    val texX = r.textureX + sn * r.textureWidth
                    val u = when (texture) {
                        side -> 92 - z
                        back -> 113 - texX
                        else -> 111 + texX
                    }
                    val v = when {
                        texture === back && joint === head && abs(r.x) > 70 -> r.textureY - 14
                        texture === back && joint === head && r.y <= 84 -> max(1, r.textureY - (84 - r.y) / 5)
                        else -> r.textureY
                    }
                    vertices.add(Point(joint, x, r.y.toDouble(), z, sn * norm, slope * norm, cs * norm,
                        u.toFloat() + 0.5f, v + 0.5f))
                }
                return start
            }
            if (texture !== previousTexture) left = column(s)
            val right = column(s + 1)
            for (j in 0 until rings.lastIndex) {
                val a = vertices[left + j].projected; val b = vertices[right + j].projected
                val c = vertices[left + j + 1].projected; val d = vertices[right + j + 1].projected
                if (rings[j].width > 0) faces.add(Face(a, b, c, texture))
                if (rings[j + 1].width > 0) faces.add(Face(b, d, c, texture))
            }
            left = right
            previousTexture = texture
        }
    }

    /** Pixels are borrowed until the next call. No files, native API, network, or scene scripts. */
    fun render(size: Int, action: String, seconds: Double, phase: Double, yawDegrees: Double): IntArray {
        buffer.clear(size)
        val time = if (seconds.isFinite()) seconds % 3600.0 else 0.0
        val yaw = Math.toRadians(if (yawDegrees.isFinite()) yawDegrees % 360.0 else 0.0)
        val sy = sin(yaw); val cy = cos(yaw)
        val walk = action == "walk"
        val climb = action == "wallclimb" || action == "climb" || action == "wallgrip"
        val wave = action == "pet" || action == "wave"
        val spring = action == "play" || action == "celebrate"
        val step = 2 * PI * when {
            phase.isFinite() && phase >= 0.0 -> phase % 1.0
            action == "wallgrip" -> 0.0
            walk -> time * 0.72
            else -> time * 1.35
        }
        val stride = sin(step)
        val breath = sin(time * 2.6)
        val bounce = when {
            walk -> 3.4 * abs(stride)
            spring -> 8.0 * abs(sin(time * 5.8))
            action == "fly" -> 5.0 * breath
            else -> 0.0
        }
        val nod = when (action) {
            "feed" -> -0.14 + 0.09 * sin(8.5 * time)
            "working" -> -0.10 + 0.022 * sin(4.0 * time)
            "jump", "wallclimb", "wallgrip" -> 0.12
            "fall", "drag" -> -0.12
            else -> 0.012 * breath
        }
        val lean = when {
            wave -> 0.105 + 0.045 * sin(7.0 * time)
            spring -> 0.11 * sin(6.0 * time)
            walk || climb -> 0.035 * stride
            action == "drag" -> 0.12 * sin(5.0 * time)
            else -> 0.018 * sin(time * 1.8)
        }
        head.pose(lean, nod, if (wave) 0.15 else 0.0, 1.8 * breath)
        hair.pose(lean * 0.55 + 0.035 * sin(time * 2.6 - 0.6), nod * 0.35, lift = breath)
        torso.pose(lean * 0.24, lift = breath * 0.8)
        for (i in 0..1) {
            val s = if (i == 0) -1.0 else 1.0
            val roll = when {
                wave && i == 1 -> -1.57 + 0.32 * sin(time * 10.0)
                spring -> -s * (1.32 + 0.21 * breath)
                action == "fly" || action == "fall" -> -s * (0.88 + 0.16 * sin(time * 5.0))
                action == "feed" -> s * 0.60
                climb -> -s * 0.14
                else -> -s * (0.04 + 0.04 * breath)
            }
            val swing = when {
                climb -> 1.80 + s * 0.54 * stride
                walk -> -s * 0.48 * stride
                action == "feed" -> 1.15 + 0.16 * breath
                action == "working" -> 0.62 + s * 0.08 * sin(10.0 * time)
                wave && i == 1 -> 0.30
                else -> 0.05
            }
            arms[i].pose(roll, swing, lift = if (climb) 8.0 * s * stride else 0.0)
            val kick = when {
                walk -> 0.57 * s * stride
                climb -> 0.30 + 0.48 * s * stride
                spring || action == "jump" -> -0.35 + s * 0.25
                action == "drag" -> s * 0.25 * sin(5.0 * time)
                else -> 0.0
            }
            legs[i].pose(pitch = kick, lift = if (walk || climb) max(0.0, s * stride) * 4.0 else 0.0)
        }
        val scale = size / 378.0
        for (i in vertices.indices) {
            val p = vertices[i]; val j = p.joint
            val x = j.xx * p.x + j.xy * p.y + j.xz * p.z + j.tx
            val y = j.yx * p.x + j.yy * p.y + j.yz * p.z + j.ty
            val z = j.zx * p.x + j.zy * p.y + j.zz * p.z + j.tz
            val cameraX = cy * x + sy * z
            val cameraZ = cy * z - sy * x
            // All rig points are within 200 units of the origin; the camera is at 1160.
            val q = 1160.0 / (1160.0 - cameraZ)
            val nx = j.xx * p.nx + j.xy * p.ny + j.xz * p.nz
            val ny = j.yx * p.nx + j.yy * p.ny + j.yz * p.nz
            val nz = j.zx * p.nx + j.zy * p.ny + j.zz * p.nz
            val facing = cy * nz - sy * nx
            val lambert = max(0.0, -0.39 * (cy * nx + sy * nz) - 0.48 * ny + 0.78 * facing)
            val shade = 0.78 + 0.31 * lambert + 0.08 * (1.0 - abs(facing))
            p.projected.set((size * 0.5 + cameraX * scale * q).toFloat(),
                (size * 0.5 + (y - 153 - bounce) * scale * q).toFloat(), q.toFloat(), p.u, p.v, shade.toFloat())
        }
        for (i in faces.indices) {
            val f = faces[i]
            buffer.triangle(f.a, f.b, f.c, f.texture)
        }
        buffer.outline()
        return buffer.pixels
    }
}
