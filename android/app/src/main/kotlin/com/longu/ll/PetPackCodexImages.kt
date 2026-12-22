package com.longu.ll

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.InterruptedIOException

/** Android-only bounded sheet slicing; never executes source package code. */
internal object PetPackCodexImages {
    fun expand(contents: PetPackArchive.Contents): PetPackArchive.Contents {
        if (contents.format != "codex") return contents
        PetPackRules.validateManifestStructure(contents.manifest)
        val json = JSONObject(String(contents.manifest, Charsets.UTF_8))
        val metadata = PetPackCodex.validateManifest(json.keys().asSequence().associateWith { json.get(it) })
        val bytes = contents.images[metadata.spritesheetPath] ?: throw IllegalArgumentException("Missing Codex sheet")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        require(bounds.outMimeType in setOf("image/png", "image/webp")) { "Invalid Codex sheet image" }
        val plan = PetPackCodex.plan(bounds.outWidth, bounds.outHeight)
        val sheet = try { BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }) } catch (error: OutOfMemoryError) { throw IllegalArgumentException("Codex sheet cannot be safely decoded", error) }
            ?: throw IllegalArgumentException("Could not decode Codex sheet")
        try {
            require(sheet.width == bounds.outWidth && sheet.height == bounds.outHeight)
            val images = linkedMapOf<String, ByteArray>()
            val paths = linkedMapOf<PetPackCodex.SourceRect, String>()
            val mirrors = mutableSetOf<String>()
            val lefts = linkedMapOf<String, String>()
            var total = 0L
            fun crop(rect: PetPackCodex.SourceRect): String = paths.getOrPut(rect) {
                if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Codex import cancelled")
                val bitmap = Bitmap.createBitmap(sheet, rect.x, rect.y, rect.width, rect.height)
                val encoded = try {
                    ByteArrayOutputStream().also { require(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }.toByteArray()
                } finally { if (bitmap !== sheet) bitmap.recycle() }
                total += encoded.size
                require(encoded.size <= PetPackRules.MAX_FILE_BYTES && total <= PetPackRules.MAX_TOTAL_BYTES)
                "frames/codex_${images.size}.png".also { images[it] = encoded }
            }
            val animations = JSONObject()
            for ((action, frames) in plan.animations) {
                animations.put(action, JSONArray().apply {
                    frames.forEach { frame ->
                        val right = crop(frame.right)
                        frame.left?.let { left ->
                            val path = crop(left)
                            lefts[right] = path
                            mirrors.add(path)
                        }
                        put(JSONObject().put("file", right).put("durationMs", frame.durationMs))
                    }
                })
            }
            val manifest = JSONObject().put("formatVersion", 1).put("name", metadata.displayName ?: "Codex v2 桌宠")
                .put("animations", animations).toString().toByteArray(Charsets.UTF_8)
            return PetPackArchive.Contents(manifest, images, "dragonbone", "Codex v2", warnings = plan.warnings +
                "已适配 Codex v2 素材；不运行原桌面程序，请自行核对素材授权", mirrorPaths = mirrors, leftPaths = lefts)
        } catch (error: OutOfMemoryError) {
            throw IllegalArgumentException("Codex frames cannot be safely allocated", error)
        } finally { sheet.recycle() }
    }
}
