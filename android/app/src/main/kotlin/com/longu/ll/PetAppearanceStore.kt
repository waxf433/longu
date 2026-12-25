package com.longu.ll

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File
import java.io.FileOutputStream

/** Persists the pet's appearance and counters in the app's private storage. */
object PetAppearanceStore {
    private const val PREFS = "pet_appearance"
    private const val LEARNING_PREFS = "pet_interaction_learning"
    private const val LEARNING_ENABLED = "enabled"
    private const val LEARNING_PET = "petScore"
    private const val LEARNING_PLAY = "playScore"
    private const val LEARNING_FEED = "feedScore"
    private const val IMAGE_FILE = "pet_custom.png"
    private const val DEFAULT_SIZE = 80
    private const val MAX_IMAGE_BYTES = 10 * 1024 * 1024

    private val lock = Any()
    private var learningWriteFailed = false

    // The overlay renders its pack/mesh directly; reading Flutter preview bytes
    // and enumerating the pack on every settings change would be wasted I/O.
    internal fun appearance(context: Context, pack: PetPackStore.Pack?): Map<String, Any?> = synchronized(lock) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        mapOf(
            "usingDefaultImage" to (pack == null &&
                (prefs.getBoolean("useDefaultImage", false) || !customImageFile(context).isFile)),
            "builtin3d" to prefs.getBoolean("builtin3d", true),
            "size" to prefs.getInt("size", DEFAULT_SIZE).coerceIn(48, 128),
            "fit" to normalizeFit(prefs.getString("fit", "contain")),
            "longPressMenu" to prefs.getBoolean("longPressMenu", false),
            "freeMovement" to prefs.getBoolean("freeMovement", true),
            "frameRate" to prefs.getInt("frameRate", 60).coerceIn(15, 120),
            "positionX" to prefs.getInt("positionX", 24),
            "positionY" to prefs.getInt("positionY", 180)
        )
    }

    fun state(context: Context, enabled: Boolean): Map<String, Any?> = synchronized(lock) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val pack = PetPackStore.active(context)
        appearance(context, pack) + mapOf(
            "enabled" to enabled,
            "manuallyClosed" to prefs.getBoolean("manuallyClosed", false),
            "imageBytes" to (PetPackStore.previewBytes(pack) ?: fallbackImage(context)),
            "petPack" to pack?.metadata(),
            "builtinMotion" to BuiltinPetStore.hasMotion(context),
            "supports3d" to true,
            "petCount" to prefs.getInt("petCount", 0).coerceAtLeast(0),
            "feedCount" to prefs.getInt("feedCount", 0).coerceAtLeast(0),
            "message" to (prefs.getString("message", "") ?: "")
        )
    }

    fun setManuallyClosed(context: Context, value: Boolean) = synchronized(lock) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean("manuallyClosed", value).apply()
    }

    // Independent of the selected pack, custom picture, size and saved overlay position.
    fun setBuiltin3D(context: Context, enabled: Boolean) = synchronized(lock) {
        check(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean("builtin3d", enabled).commit()) { "Could not save 3D pet setting" }
    }

    fun isManuallyClosed(context: Context): Boolean = synchronized(lock) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean("manuallyClosed", false)
    }

    fun saveAppearance(
        context: Context,
        imageBytes: ByteArray?,
        resetImage: Boolean,
        size: Int,
        fit: String?,
        longPressMenu: Boolean?,
        freeMovement: Boolean?,
        frameRate: Int?
    ) = synchronized(lock) {
        val normalizedFit = normalizeFitOrThrow(fit)
        val normalizedSize = size.coerceIn(48, 128)
        val editor = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
        if (imageBytes != null) {
            if (imageBytes.size > MAX_IMAGE_BYTES) {
                throw IllegalArgumentException("Pet image must be at most 10 MB")
            }
            val normalized = writeNormalizedImage(context, imageBytes)
            try { PetPackStore.importImage(context, normalized) }
            finally { normalized.delete() }
        } else if (resetImage) {
            // Preserve the old fallback even if migration was postponed by library capacity.
            PetPackStore.deactivate(context)
            editor.putBoolean("useDefaultImage", true)
        }
        // Omitted options retain their stored values without reading a full image snapshot.
        if (longPressMenu != null) editor.putBoolean("longPressMenu", longPressMenu)
        if (freeMovement != null) editor.putBoolean("freeMovement", freeMovement)
        if (frameRate != null) editor.putInt("frameRate", frameRate.coerceIn(15, 120))
        editor.putInt("size", normalizedSize).putString("fit", normalizedFit).apply()
    }

    fun savePosition(context: Context, x: Int, y: Int) = synchronized(lock) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putInt("positionX", x.coerceAtLeast(0))
            .putInt("positionY", y.coerceAtLeast(0))
            .apply()
    }

    internal fun learning(context: Context): PetInteractionLearning = synchronized(lock) {
        readLearning(learningPrefs(context))
    }

    fun learningState(context: Context): Map<String, Any> = learning(context).state()

    fun setLearningEnabled(context: Context, enabled: Boolean): Map<String, Any> = synchronized(lock) {
        val prefs = learningPrefs(context)
        saveLearningControl(prefs, readLearning(prefs).withEnabled(enabled))
    }

    fun resetLearning(context: Context): Map<String, Any> = synchronized(lock) {
        val prefs = learningPrefs(context)
        saveLearningControl(prefs, readLearning(prefs).reset())
    }

    fun interact(context: Context, action: String): String = synchronized(lock) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val editor = prefs.edit()
        val message = when (action) {
            "pet" -> {
                editor.putInt("petCount", (prefs.getInt("petCount", 0).toLong() + 1L).coerceIn(0L, Int.MAX_VALUE.toLong()).toInt())
                "摸摸我啦，今天也要开心呀"
            }
            "feed" -> {
                editor.putInt("feedCount", (prefs.getInt("feedCount", 0).toLong() + 1L).coerceIn(0L, Int.MAX_VALUE.toLong()).toInt())
                "吃饱啦，谢谢你！"
            }
            "play" -> "和我一起玩吧！"
            else -> throw IllegalArgumentException("Unknown pet action")
        }
        editor.putString("message", message).apply()
        val learningPrefs = learningPrefs(context)
        val previous = readLearning(learningPrefs)
        val next = previous.record(action)
        if (next !== previous) learningPrefs.edit().writeScores(next).apply()
        message
    }

    private fun learningPrefs(context: Context): SharedPreferences =
        context.getSharedPreferences(LEARNING_PREFS, Context.MODE_PRIVATE)

    private fun readLearning(prefs: SharedPreferences): PetInteractionLearning {
        val enabled = !learningWriteFailed && try {
            prefs.getBoolean(LEARNING_ENABLED, false)
        } catch (_: ClassCastException) {
            false
        }
        if (!enabled) return PetInteractionLearning.restore(false)
        return try {
            PetInteractionLearning.restore(true, prefs.getInt(LEARNING_PET, 0),
                prefs.getInt(LEARNING_PLAY, 0), prefs.getInt(LEARNING_FEED, 0))
        } catch (_: ClassCastException) {
            PetInteractionLearning.restore(true)
        }
    }

    private fun saveLearningControl(prefs: SharedPreferences, learning: PetInteractionLearning): Map<String, Any> {
        val editor = prefs.edit().writeScores(learning)
        if (learning.enabled) editor.putBoolean(LEARNING_ENABLED, true) else editor.remove(LEARNING_ENABLED)
        // commit() orders this after prior score writes and only acknowledges durable changes.
        // A failed commit can still have changed Android's in-memory preferences; fail closed.
        learningWriteFailed = true
        check(editor.commit()) { "Could not save pet learning settings" }
        learningWriteFailed = false
        return learning.state()
    }

    private fun SharedPreferences.Editor.writeScores(learning: PetInteractionLearning): SharedPreferences.Editor = apply {
        if (learning.hasLearned) {
            putInt(LEARNING_PET, learning.petScore)
            putInt(LEARNING_PLAY, learning.playScore)
            putInt(LEARNING_FEED, learning.feedScore)
        } else {
            remove(LEARNING_PET)
            remove(LEARNING_PLAY)
            remove(LEARNING_FEED)
        }
    }

    private fun normalizeFit(fit: String?): String = if (fit == "cover") "cover" else "contain"

    private fun normalizeFitOrThrow(fit: String?): String = when (fit) {
        "contain", "cover" -> fit
        else -> throw IllegalArgumentException("fit must be contain or cover")
    }

    private fun customImageFile(context: Context): File = File(context.filesDir, IMAGE_FILE)

    internal fun fallbackImage(context: Context): ByteArray? {
        val custom = customImageFile(context)
        val useDefault = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean("useDefaultImage", false)
        if (!useDefault && custom.isFile) {
            try {
                val bytes = if (custom.length() <= MAX_IMAGE_BYTES) custom.readBytes() else ByteArray(0)
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                if (bounds.outWidth in 1..512 && bounds.outHeight in 1..512) {
                    return bytes
                }
            } catch (_: Exception) {
                // A damaged custom image falls back to the bundled image.
            }
        }
        return try {
            context.assets.open("flutter_assets/assets/pets/dafeiyu/front.png").use { it.readBytes() }
        } catch (_: Exception) {
            null
        }
    }

    private fun writeNormalizedImage(context: Context, source: ByteArray): File {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(source, 0, source.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw IllegalArgumentException("Invalid pet image")
        }
        var sample = 1
        while (bounds.outWidth / sample > 512 || bounds.outHeight / sample > 512) sample *= 2
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = try {
            BitmapFactory.decodeByteArray(source, 0, source.size, options)
        } catch (error: OutOfMemoryError) {
            throw IllegalArgumentException("Pet image is too large to decode", error)
        } ?: throw IllegalArgumentException("Invalid pet image")
        val bitmap = if (decoded.width > 512 || decoded.height > 512) {
            val scale = minOf(512f / decoded.width, 512f / decoded.height)
            Bitmap.createScaledBitmap(
                decoded,
                (decoded.width * scale).toInt().coerceAtLeast(1),
                (decoded.height * scale).toInt().coerceAtLeast(1),
                true
            ).also { if (it !== decoded) decoded.recycle() }
        } else {
            decoded
        }
        val temp = File.createTempFile("pet_custom", ".tmp", context.filesDir)
        var completed = false
        try {
            FileOutputStream(temp).use { output ->
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) {
                    throw IllegalArgumentException("Could not encode pet image")
                }
                output.flush()
                output.fd.sync()
            }
            completed = true
            return temp
        } finally {
            bitmap.recycle()
            if (!completed && temp.exists()) temp.delete()
        }
    }
}
