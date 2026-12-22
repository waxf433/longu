package com.longu.ll

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.util.AtomicFile
import java.io.File

/** Trusted bundled frames, independent of the imported library and its active pointer. */
internal object BuiltinPetStore {
    private const val TOKEN = "00000000-0000-4000-8000-000000000002"
    private const val ASSETS = "flutter_assets/assets/pets/dafeiyu/"
    private val lock = Any()
    private var cached: PetPackStore.Pack? = null

    fun pack(context: Context): PetPackStore.Pack = synchronized(lock) {
        cached?.let { return@synchronized it }
        try {
            val directory = File(context.filesDir.canonicalFile, "builtin_dafeiyu_v1").apply {
                check(isDirectory || mkdir()) { "Could not create bundled pet directory" }
                check(canonicalFile == absoluteFile && canonicalFile.parentFile == context.filesDir.canonicalFile)
            }
            // Regenerate once per process, so an interrupted earlier write needs no manifest recovery.
            val front = normalize(context, directory, "front", false)
            val side = normalize(context, directory, "side", true)
            val back = normalize(context, directory, "back", false)
            val animations = linkedMapOf(
                "idle" to front, "walk" to side, "climb" to back, "drag" to side,
                "jump" to front, "fall" to front, "fly" to side,
                "pet" to front, "feed" to front, "play" to front
            ).mapValues { (_, file) -> listOf(PetPackStore.Frame(file, 1000)) }
            PetPackStore.Pack(TOKEN, "DeepSeek 大肥鱼", "1190fasheqi/dafeiyu-pet · 社区二创", "MIT", animations)
                .also { cached = it }
        } catch (error: OutOfMemoryError) {
            throw IllegalArgumentException("Bundled pet cannot be safely decoded", error)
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
