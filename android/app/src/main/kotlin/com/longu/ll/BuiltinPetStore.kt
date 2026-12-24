package com.longu.ll

import android.content.Context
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
    // Revisioned directories prevent a previous same-name/same-length cache from supplying old pixels.
    private const val MOTION_DIR = "builtin_dafeiyu_motion_v2"
    private const val STILL_DIR = "builtin_dafeiyu_still_v2"
    private const val MAX_MOTION_FRAMES = 256
    private const val MAX_MOTION_BYTES = 5 * 1024 * 1024
    private const val MAX_FRAME_BYTES = 512 * 1024
    private val stillNames = listOf("front", "side", "back")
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
        val (front, side, back) = loadStills(context)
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

    private fun loadStills(context: Context): List<File> {
        val directory = builtinDirectory(context, STILL_DIR)
        return stillNames.map { name ->
            val filename = "shown-$name.webp"
            val bytes = context.assets.open(ASSETS + filename).use { readBounded(it, MAX_FRAME_BYTES) }
            require(bytes != null && isWebp(bytes)) { "Invalid bundled still frame" }
            File(directory, filename).also {
                check(writeFrame(it, bytes)) { "Could not write bundled still frame" }
            }
        }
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
        val readyNow = try { ready.readText() } catch (_: Exception) { "" }
        val existing = expectedFiles.all {
            val file = File(directory, it)
            file.isFile && file.length() in 1..MAX_FRAME_BYTES.toLong()
        }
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
                if (!writeFrame(File(directory, name), bytes)) return null
            }
            try {
                ready.writeText(digest)
            } catch (_: Exception) {
                return null
            }
        }
        val (front, side, back) = loadStills(context)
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
        // An older bundle without this optional track retains its back-view climb.
        if (parsed.containsKey("wallclimb")) {
            val wallClimb = frames("wallclimb")
            animations["wallclimb"] = wallClimb
            animations["wallgrip"] = wallClimb.take(1)
        }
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

    private fun writeFrame(target: File, bytes: ByteArray): Boolean {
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
            false
        }
    }
}
