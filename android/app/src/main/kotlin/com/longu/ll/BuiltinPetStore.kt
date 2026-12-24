package com.longu.ll

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException
import java.io.InputStream
import java.security.MessageDigest
import org.json.JSONObject

/** Trusted bundled frames, independent of the imported library and its active pointer. */
internal object BuiltinPetStore {
    private const val TOKEN = "00000000-0000-4000-8000-000000000002"
    private const val MOTION_TOKEN = "00000000-0000-4000-8000-000000000003"
    private const val ASSETS = "flutter_assets/assets/pets/dafeiyu/"
    private const val MOTION_ASSETS = "flutter_assets/assets/pets/dafeiyu_motion/"
    private const val MOTION_MANIFEST = MOTION_ASSETS + "manifest.json"
    private const val MOTION_DIR = "builtin_dafeiyu_motion_v1"
    private const val MAX_MOTION_FRAMES = 256
    private const val MAX_MOTION_BYTES = 5 * 1024 * 1024
    private const val MAX_FRAME_BYTES = 512 * 1024
    private val frameName = Regex("[a-z]+-[0-9]{2}\\.webp")
    private val actionName = Regex("[a-z]{1,24}")
    private val lock = Any()
    private var cached: PetPackStore.Pack? = null

    fun hasMotion(context: Context): Boolean = try {
        context.assets.open(MOTION_MANIFEST).use { true }
    } catch (_: FileNotFoundException) {
        false
    } catch (_: Exception) {
        false
    }

    fun pack(context: Context): PetPackStore.Pack = synchronized(lock) {
        cached?.let { return@synchronized it }
        try {
            val motion = try {
                loadMotion(context)
            } catch (_: Exception) {
                null
            }
            val loaded = motion ?: staticPack(context)
            cached = loaded
            loaded
        } catch (error: OutOfMemoryError) {
            throw IllegalArgumentException("Bundled pet cannot be safely decoded", error)
        }
    }

    private fun staticPack(context: Context): PetPackStore.Pack {
        val directory = builtinDirectory(context, "builtin_dafeiyu_v1")
        // Regenerate once per process, so an interrupted earlier write needs no manifest recovery.
        val front = normalize(context, directory, "front", false)
        val side = normalize(context, directory, "side", true)
        val back = normalize(context, directory, "back", false)
        val animations = linkedMapOf(
            "idle" to front, "walk" to side, "climb" to back, "drag" to side,
            "jump" to front, "fall" to front, "fly" to side,
            "pet" to front, "feed" to front, "play" to front
        ).mapValues { (_, file) -> listOf(PetPackStore.Frame(file, 1000)) }
        return PetPackStore.Pack(TOKEN, "DeepSeek 大肥鱼", "1190fasheqi/dafeiyu-pet · 社区二创", "MIT", animations)
    }

    private fun builtinDirectory(context: Context, name: String): File =
        File(context.filesDir.canonicalFile, name).apply {
            check(isDirectory || mkdir()) { "Could not create bundled pet directory" }
            check(canonicalFile == absoluteFile && canonicalFile.parentFile == context.filesDir.canonicalFile)
        }

    private fun loadMotion(context: Context): PetPackStore.Pack? {
        val manifestBytes = try {
            context.assets.open(MOTION_MANIFEST).use { readBounded(it, 64 * 1024) }
        } catch (_: Exception) {
            return null
        }
        manifestBytes ?: return null
        val manifest = try {
            JSONObject(String(manifestBytes, Charsets.UTF_8))
        } catch (_: Exception) {
            return null
        }
        val parsed = linkedMapOf<String, List<Pair<String, Int>>>()
        var totalFrames = 0
        val names = manifest.keys().asSequence().toList()
        if (names.size > 16 || names.isEmpty()) return null
        for (action in names) {
            if (!actionName.matches(action)) return null
            val array = manifest.optJSONArray(action) ?: return null
            if (array.length() !in 1..64) return null
            val entries = mutableListOf<Pair<String, Int>>()
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: return null
                val file = item.optString("file", "")
                val duration = item.optInt("durationMs", -1)
                if (!frameName.matches(file) || !file.startsWith("$action-") || duration !in 50..2000) return null
                entries += file to duration
            }
            parsed[action] = entries
            totalFrames += entries.size
            if (totalFrames > MAX_MOTION_FRAMES) return null
        }
        if (!listOf("idle", "walk", "wave", "feed", "play", "drag", "working", "celebrate").all { parsed.containsKey(it) }) {
            return null
        }
        val digest = MessageDigest.getInstance("SHA-256").digest(manifestBytes)
            .joinToString("") { "%02x".format(it) }
        val directory = builtinDirectory(context, MOTION_DIR)
        val ready = File(directory, ".ready")
        val expectedFiles = parsed.values.flatten().map { it.first }.toSet()
        val expectedStatic = setOf("front.png", "side.png", "back.png")
        val readyNow = try { ready.readText() } catch (_: Exception) { "" }
        val existing = expectedFiles.all {
            val file = File(directory, it)
            file.isFile && file.length() in 1..MAX_FRAME_BYTES.toLong()
        } && expectedStatic.all { File(directory, it).isFile }
        if (readyNow != digest || !existing) {
            // Materialize only when the cache marker or a file is missing. Invalid bundled
            // data fails closed to the static copy rather than leaving a half-active pack.
            var bytesWritten = 0L
            for (name in expectedFiles) {
                val bytes = try {
                    context.assets.open(MOTION_ASSETS + name).use {
                        readBounded(it, MAX_FRAME_BYTES)
                    }
                } catch (_: Exception) {
                    return null
                } ?: return null
                if (!isWebp(bytes)) return null
                bytesWritten += bytes.size
                if (bytesWritten > MAX_MOTION_BYTES) return null
                writeIfChanged(File(directory, name), bytes) ?: return null
            }
            val front = try { normalize(context, directory, "front", false) } catch (_: Exception) { null }
                ?: return null
            val side = try { normalize(context, directory, "side", true) } catch (_: Exception) { null }
                ?: return null
            val back = try { normalize(context, directory, "back", false) } catch (_: Exception) { null }
                ?: return null
            try {
                ready.writeText(digest)
            } catch (_: Exception) {
                return null
            }
            // The normalized files are reused below; keep local references to avoid extra work.
            return motionPack(directory, parsed, front, side, back)
        }
        val front = File(directory, "front.png")
        val side = File(directory, "side.png")
        val back = File(directory, "back.png")
        return motionPack(directory, parsed, front, side, back)
    }

    private fun motionPack(
        directory: File,
        parsed: Map<String, List<Pair<String, Int>>>,
        front: File,
        side: File,
        back: File,
    ): PetPackStore.Pack {
        fun frames(action: String): List<PetPackStore.Frame> =
            parsed.getValue(action).map { (name, duration) ->
                PetPackStore.Frame(File(directory, name), duration)
            }
        fun still(file: File) = listOf(PetPackStore.Frame(file, 1000))
        val animations = linkedMapOf(
            "idle" to frames("idle"),
            "walk" to frames("walk"),
            "jump" to still(front),
            "fall" to still(front),
            "fly" to still(side),
            "climb" to still(back),
            "drag" to frames("drag"),
            "pet" to frames("wave"),
            "feed" to frames("feed"),
            "play" to frames("play"),
            "working" to frames("working"),
            "celebrate" to frames("celebrate"),
            "stretch" to if (parsed.containsKey("stretch")) frames("stretch") else frames("idle"),
        )
        return PetPackStore.Pack(
            MOTION_TOKEN,
            "DeepSeek 大肥鱼 · 灵动版",
            "PC2005-cloud/dsh-pet · 1190fasheqi/dafeiyu-pet · 社区二创",
            "CC BY-NC-SA 4.0",
            animations,
        )
    }

    private fun readBounded(stream: InputStream, limit: Int): ByteArray? {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val count = stream.read(buffer)
            if (count < 0) break
            if (out.size() + count > limit) return null
            out.write(buffer, 0, count)
        }
        return out.toByteArray()
    }

    private fun isWebp(bytes: ByteArray): Boolean =
        bytes.size >= 12 &&
            bytes[0] == 'R'.code.toByte() && bytes[1] == 'I'.code.toByte() &&
            bytes[2] == 'F'.code.toByte() && bytes[3] == 'F'.code.toByte() &&
            bytes[8] == 'W'.code.toByte() && bytes[9] == 'E'.code.toByte() &&
            bytes[10] == 'B'.code.toByte() && bytes[11] == 'P'.code.toByte()

    private fun writeIfChanged(target: File, bytes: ByteArray): Boolean? {
        if (target.isFile && target.length() == bytes.size.toLong()) return true
        return try {
            val atomic = AtomicFile(target)
            val output = atomic.startWrite()
            try {
                output.write(bytes)
                atomic.finishWrite(output)
            } catch (error: Throwable) {
                atomic.failWrite(output)
                throw error
            }
            true
        } catch (_: Exception) {
            null
        }
    }

    private fun normalize(context: Context, directory: File, name: String, mirror: Boolean): File {
        val asset = "$ASSETS$name.png"
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.assets.open(asset).use { BitmapFactory.decodeStream(it, null, bounds) }
        require(bounds.outWidth in 1..32768 && bounds.outHeight in 1..32768 && bounds.outMimeType == "image/png") {
            "Invalid bundled pet image"
        }
        var sample = 1
        while ((bounds.outWidth + sample - 1) / sample > 512 ||
            (bounds.outHeight + sample - 1) / sample > 512) sample *= 2
        val decoded = context.assets.open(asset).use {
            BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            })
        } ?: throw IllegalArgumentException("Could not decode bundled pet image")
        try {
            val scale = minOf(1f, 512f / maxOf(decoded.width, decoded.height))
            val width = (decoded.width * scale).toInt().coerceIn(1, 512)
            val height = (decoded.height * scale).toInt().coerceIn(1, 512)
            val normalized = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            try {
                val canvas = Canvas(normalized)
                // The source side faces left; the player expects right-facing canonical frames.
                if (mirror) canvas.scale(-1f, 1f, width / 2f, height / 2f)
                canvas.drawBitmap(decoded, null, RectF(0f, 0f, width.toFloat(), height.toFloat()),
                    Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
                val target = File(directory, "$name.png")
                val atomic = AtomicFile(target)
                val output = atomic.startWrite()
                try {
                    check(normalized.compress(Bitmap.CompressFormat.PNG, 100, output)) { "Could not encode bundled pet frame" }
                    atomic.finishWrite(output)
                } catch (error: Throwable) {
                    atomic.failWrite(output)
                    throw error
                }
                return target
            } finally { normalized.recycle() }
        } finally { decoded.recycle() }
    }
}
