package com.longu.ll

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.util.UUID

/** App-private, data-only character packages. The active pointer is the sole activation commit. */
object PetPackStore {
    data class Frame(val file: File, val durationMs: Int, val leftFile: File? = null)
    data class Pack(val token: String, val name: String, val author: String, val license: String,
                    val animations: Map<String, List<Frame>>, val format: String = "dragonbone") {
        fun metadata(): Map<String, Any> = mapOf("name" to name, "author" to author, "license" to license,
            "animations" to animations.mapValues { it.value.size }, "format" to format)
    }
    private val lock = Any()
    private var loaded = false
    private var current: Pack? = null
    private var staged: Pack? = null
    private var importingToken: String? = null
    private val tokenPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")

    fun active(context: Context): Pack? = synchronized(lock) {
        if (!loaded) {
            current = try {
                val token = pointer(context).openRead().use {
                    val bytes = ByteArray(37)
                    val size = it.read(bytes)
                    require(size == 36 && it.read() == -1)
                    String(bytes, 0, size, Charsets.UTF_8)
                }
                require(tokenPattern.matches(token))
                readPack(packDirectory(context, token), token)
            } catch (_: Exception) { null }
            loaded = true
        }
        current
    }

    fun previewBytes(context: Context): ByteArray? = active(context)?.animations?.get("idle")?.firstOrNull()?.file?.let {
        try { if (it.length() <= PetPackRules.MAX_FILE_BYTES) it.readBytes() else null } catch (_: Exception) { null }
    }

    /** Runs on the activity's single import executor. Input lifetime is owned by the caller. */
    fun stage(context: Context, input: InputStream): Map<String, Any> {
        val token = UUID.randomUUID().toString()
        synchronized(lock) {
            active(context)
            staged?.let { deletePack(context, it.token) }
            staged = null
            check(importingToken == null) { "Another pet pack import is running" }
            importingToken = token
            cleanupUnused(context)
        }
        var completed = false
        try {
            val directory = packDirectory(context, token)
            check(directory.mkdir()) { "Could not create private pack stage" }
            val zip = File(directory, "source.zip")
            PetPackArchive.copyZip(input, zip)
            val contents = PetPackArchive.scan(zip)
            val warnings = mutableListOf<String>()
            var directional: PetDirectionalFrames.Result? = null
            val manifest = if (contents.format == "shimeji") {
                val parsed = PetPackShimeji.parse(contents)
                warnings.addAll(parsed.warnings)
                val bounds = mutableMapOf<String, Pair<Int, Int>>()
                directional = PetDirectionalFrames.plan(parsed.animations) { path ->
                    bounds.getOrPut(path) { imageBounds(contents.images.getValue(path)).let { it.outWidth to it.outHeight } }
                }
                warnings.add("静态 ImageAnchor 已按左右素材共用画布对齐；未指定时使用 Image 底部中心。ImageRight 按独立右向图片播放，未提供时使用 Image 的镜像")
                val actions = JSONObject()
                parsed.animations.forEach { (action, frames) ->
                    actions.put(action, JSONArray().apply { frames.forEach {
                        put(JSONObject().put("file", it.path).put("durationMs", it.durationMs))
                    } })
                }
                JSONObject().put("formatVersion", 1).put("name", contents.sourceName).put("animations", actions).toString().toByteArray(Charsets.UTF_8)
            } else contents.manifest
            if (contents.format == "dragonbone") PetPackRules.validateManifestStructure(manifest)
            val json = try {
                JSONObject(String(manifest, Charsets.UTF_8))
            } catch (error: StackOverflowError) {
                throw IllegalArgumentException("Manifest nesting exceeds parser limits", error)
            }
            require(json.opt("formatVersion") is Number && json.getDouble("formatVersion") == 1.0) { "Unsupported formatVersion" }
            requireKeys(json, setOf("formatVersion", "name", "author", "license", "animations"))
            val name = text(json, "name", 80, true)
            val author = text(json, "author", 120, false)
            val license = text(json, "license", 500, false)
            val animationsJson = json.optJSONObject("animations") ?: throw IllegalArgumentException("animations must be an object")
            requireKeys(animationsJson, PetPackRules.actions)
            val animations = linkedMapOf<String, List<Frame>>()
            data class NormalizedKey(val path: String, val source: PetFrameLayout.Source?, val mirror: Boolean)
            val normalized = linkedMapOf<NormalizedKey, File>()
            val usedPaths = mutableSetOf<String>()
            var normalizedBytes = 0L
            fun normalizedFile(path: String, variant: PetDirectionalFrames.Variant? = null): File {
                usedPaths.add(path)
                return normalized.getOrPut(NormalizedKey(path, variant?.source, variant?.mirror ?: false)) {
                    val bytes = contents.images[path] ?: throw IllegalArgumentException("Missing frame image: $path")
                    val target = File(directory, "frame_${normalized.size}.png")
                    if (normalizeImage(bytes, target, variant?.source, directional?.layout, variant?.mirror ?: false))
                        warnings.add("图片已缩小至512像素以内：$path")
                    normalizedBytes += target.length()
                    require(normalizedBytes <= PetPackRules.MAX_TOTAL_BYTES - PetPackRules.MAX_VALIDATED_BYTES) {
                        "Normalized pack exceeds 24 MB"
                    }
                    target
                }
            }
            if (author == "未注明") warnings.add("作者未注明")
            if (license == "未注明") warnings.add("许可未注明；导入不代表已获授权")
            for (action in animationsJson.keys()) {
                val array = animationsJson.optJSONArray(action) ?: throw IllegalArgumentException("Animation must be a frame array: $action")
                val frameLimit = if (contents.format == "shimeji") PetPackRules.MAX_SHIMEJI_FRAMES else PetPackRules.MAX_FRAMES
                require(array.length() in 1..frameLimit) { "Each action requires 1..$frameLimit frames" }
                val frames = mutableListOf<Frame>()
                for (index in 0 until array.length()) {
                    val frame = array.optJSONObject(index) ?: throw IllegalArgumentException("Invalid frame")
                    requireKeys(frame, setOf("file", "durationMs"))
                    val path = frame.opt("file") as? String ?: throw IllegalArgumentException("Frame file is required")
                    require(PetPackRules.imagePath(path)) { "Invalid frame image path" }
                    val rawDuration = frame.opt("durationMs") as? Number
                        ?: throw IllegalArgumentException("Frame durationMs is required")
                    val duration = if (contents.format == "shimeji") PetPackRules.playbackDuration(rawDuration) else PetPackRules.duration(rawDuration)
                    val pair = directional?.animations?.getValue(action)?.get(index)
                    val image = pair?.right?.let { normalizedFile(it.path, it) } ?: normalizedFile(path)
                    val leftImage = pair?.left?.let { normalizedFile(it.path, it) }
                    frames.add(Frame(image, duration, leftImage))
                }
                animations[action] = frames
            }
            require(animations.containsKey("idle")) { "idle animation is required" }
            if (contents.images.size > usedPaths.size) warnings.add("未使用的图片不会导入")
            val pack = Pack(token, name, author, license, animations, contents.format)
            writePack(directory, pack)
            check(zip.canonicalFile.parentFile == directory.canonicalFile)
            check(zip.delete()) { "Could not remove temporary ZIP" }
            if (Thread.currentThread().isInterrupted) throw java.io.InterruptedIOException("Import cancelled")
            val preview = pack.animations.getValue("idle").first().file.readBytes()
            synchronized(lock) { staged = pack }
            completed = true
            return pack.metadata() + mapOf("token" to token, "warnings" to warnings.distinct(), "previewBytes" to preview)
        } finally {
            synchronized(lock) {
                if (importingToken == token) importingToken = null
                if (!completed) deletePack(context, token)
            }
        }
    }

    fun confirm(context: Context, token: String) = synchronized(lock) {
        val pack = staged?.takeIf { it.token == token } ?: throw IllegalArgumentException("Pet pack preview expired")
        val atomic = pointer(context)
        val output = atomic.startWrite()
        try {
            output.write(token.toByteArray(Charsets.UTF_8))
            atomic.finishWrite(output)
        } catch (error: Exception) {
            atomic.failWrite(output)
            throw error
        }
        current = pack
        loaded = true
        staged = null
        cleanupUnused(context)
    }

    fun cancel(context: Context, token: String) = synchronized(lock) {
        val pack = staged?.takeIf { it.token == token } ?: return@synchronized
        deletePack(context, pack.token)
        staged = null
    }

    /** Stage-only read on the activity's single pack executor; never consults the active pointer. */
    fun preview(token: String, action: String, facingLeft: Boolean): Map<String, Any> {
        try {
            checkPreviewInterrupted()
            val pack = synchronized(lock) {
                val value = staged?.takeIf { it.token == token }
                    ?: throw IllegalArgumentException("Pet pack preview expired")
                // No lock is held during file IO or Bitmap work. Own immutable frame-list snapshots.
                value.copy(animations = value.animations.mapValues { it.value.toList() })
            }
            val selectedAction = PetPackPreviewPlan.action(action, pack.animations.keys)
            val files = linkedMapOf<String, File>()
            val plan = PetPackPreviewPlan.build(pack.animations.getValue(selectedAction).map { frame ->
                val file = if (facingLeft) frame.leftFile ?: frame.file else frame.file
                files[file.absolutePath] = file
                PetPackPreviewPlan.Frame(file.absolutePath, frame.durationMs)
            })
            val images = plan.imageKeys.map { key ->
                checkPreviewInterrupted()
                previewImage(files.getValue(key), facingLeft)
            }
            require(images.size <= PetPackPreviewPlan.MAX_FRAMES &&
                images.sumOf { it.size.toLong() } <= PetPackPreviewPlan.MAX_TOTAL_BYTES) { "Preview exceeds image budget" }
            val result = mapOf(
                "action" to selectedAction,
                "images" to images,
                "frames" to plan.frames.map { mapOf("image" to it.image, "durationMs" to it.durationMs) },
                "totalFrames" to plan.totalFrames,
                "truncated" to plan.truncated
            )
            checkPreviewInterrupted()
            synchronized(lock) {
                require(staged?.token == token) { "Pet pack preview expired" }
            }
            return result
        } catch (error: OutOfMemoryError) {
            throw IllegalArgumentException("Preview cannot be safely allocated", error)
        }
    }

    private fun checkPreviewInterrupted() {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException("Preview cancelled")
    }

    private fun previewImage(file: File, facingLeft: Boolean): ByteArray {
        checkPreviewInterrupted()
        require(file.isFile && file.length() in 1..PetPackRules.MAX_FILE_BYTES.toLong()) { "Invalid staged frame image" }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        require(bounds.outWidth in 1..512 && bounds.outHeight in 1..512 && bounds.outMimeType == "image/png") {
            "Invalid staged frame dimensions"
        }
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= PetPackPreviewPlan.MAX_SIDE) sample *= 2
        checkPreviewInterrupted()
        val decoded = BitmapFactory.decodeFile(file.absolutePath, BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }) ?: throw IllegalArgumentException("Could not decode staged frame")
        try {
            require(decoded.width in 1..512 && decoded.height in 1..512) { "Decoded staged frame exceeds limits" }
            var side = PetPackPreviewPlan.MAX_SIDE
            while (true) {
                checkPreviewInterrupted()
                val scale = minOf(1.0, side.toDouble() / maxOf(decoded.width, decoded.height))
                val width = maxOf(1, (decoded.width * scale).toInt())
                val height = maxOf(1, (decoded.height * scale).toInt())
                val thumbnail = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                val bytes = try {
                    val canvas = Canvas(thumbnail)
                    // The overlay selects leftFile first and then flips the entire view.
                    if (facingLeft) canvas.scale(-1f, 1f, width / 2f, height / 2f)
                    canvas.drawBitmap(decoded, null, RectF(0f, 0f, width.toFloat(), height.toFloat()),
                        Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
                    val output = ByteArrayOutputStream()
                    val bounded = object : OutputStream() {
                        override fun write(value: Int) {
                            require(output.size() < PetPackPreviewPlan.MAX_IMAGE_BYTES) { "Preview PNG exceeds limit" }
                            output.write(value)
                        }
                        override fun write(buffer: ByteArray, offset: Int, length: Int) {
                            require(length <= PetPackPreviewPlan.MAX_IMAGE_BYTES - output.size()) { "Preview PNG exceeds limit" }
                            output.write(buffer, offset, length)
                        }
                    }
                    require(thumbnail.compress(Bitmap.CompressFormat.PNG, 100, bounded)) { "Could not encode preview PNG" }
                    output.toByteArray()
                } finally { thumbnail.recycle() }
                checkPreviewInterrupted()
                if (bytes.size <= PetPackPreviewPlan.IMAGE_BUDGET_BYTES) return bytes
                require(side > 1) { "Preview PNG exceeds image budget" }
                side = maxOf(1, side / 2)
            }
        } finally { decoded.recycle() }
    }

    fun deactivate(context: Context) = synchronized(lock) {
        active(context)
        val atomic = pointer(context)
        val output = atomic.startWrite()
        try {
            output.write(ByteArray(0))
            atomic.finishWrite(output)
        } catch (error: Exception) {
            atomic.failWrite(output)
            throw error
        }
        current = null
        loaded = true
        cleanupUnused(context)
    }

    private fun requireKeys(json: JSONObject, allowed: Set<String>) {
        for (key in json.keys()) require(key in allowed) { "Unsupported manifest field: $key" }
    }

    private fun text(json: JSONObject, key: String, max: Int, required: Boolean): String {
        if (!json.has(key)) {
            require(!required) { "$key is required" }
            return "未注明"
        }
        val value = json.get(key) as? String ?: throw IllegalArgumentException("$key must be text")
        require(value.length <= max) { "$key is too long" }
        if (value.isBlank()) {
            require(!required) { "$key is required" }
            return "未注明"
        }
        return value
    }

    private fun imageBounds(source: ByteArray): BitmapFactory.Options {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(source, 0, source.size, bounds)
        require(bounds.outWidth in 1..32768 && bounds.outHeight in 1..32768) { "Invalid or excessive image dimensions" }
        require(bounds.outMimeType in setOf("image/png", "image/jpeg", "image/webp")) { "Unsupported encoded image" }
        return bounds
    }

    private fun normalizeImage(source: ByteArray, target: File,
                               placement: PetFrameLayout.Source? = null, layout: PetFrameLayout.Canvas? = null,
                               mirror: Boolean = false): Boolean {
        if (Thread.currentThread().isInterrupted) throw java.io.InterruptedIOException("Import cancelled")
        val bounds = imageBounds(source)
        val sample = PetFrameLayout.decodeSample(bounds.outWidth, bounds.outHeight)
        val bitmap = try {
            BitmapFactory.decodeByteArray(source, 0, source.size, BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            })
        } catch (error: OutOfMemoryError) { throw IllegalArgumentException("Image cannot be safely decoded", error) }
            ?: throw IllegalArgumentException("Invalid frame image")
        try {
            require(bitmap.width <= 512 && bitmap.height <= 512) { "Decoded frame exceeds 512 pixels" }
            if (placement != null && layout != null) {
                val aligned = try { Bitmap.createBitmap(layout.size, layout.size, Bitmap.Config.ARGB_8888) }
                    catch (error: OutOfMemoryError) { throw IllegalArgumentException("Frame canvas cannot be allocated", error) }
                try {
                    val rect = layout.place(placement)
                    val canvas = Canvas(aligned)
                    // Left sources are pre-mirrored so the existing view flip restores the original.
                    // An explicit right source is already right-facing and must not be mirrored.
                    if (mirror) canvas.scale(-1f, 1f, layout.size / 2f, layout.size / 2f)
                    canvas.drawBitmap(bitmap, null, RectF(rect.left, rect.top, rect.left + rect.width, rect.top + rect.height),
                        Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
                    target.outputStream().use { require(aligned.compress(Bitmap.CompressFormat.PNG, 100, it)) { "Could not encode aligned frame" } }
                } finally { aligned.recycle() }
            } else {
                target.outputStream().use { require(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) { "Could not encode frame" } }
            }
            require(target.length() <= PetPackRules.MAX_FILE_BYTES) { "Normalized frame is too large" }
        } finally { bitmap.recycle() }
        return sample > 1
    }

    private fun writePack(directory: File, pack: Pack) {
        val animations = JSONObject()
        pack.animations.forEach { (action, frames) ->
            animations.put(action, JSONArray().apply { frames.forEach { frame ->
                put(JSONObject().put("file", frame.file.name).put("durationMs", frame.durationMs).apply {
                    frame.leftFile?.let { put("leftFile", it.name) }
                })
            } })
        }
        val manifest = JSONObject().put("name", pack.name).put("author", pack.author)
            .put("license", pack.license).put("format", pack.format).put("animations", animations).toString()
        require(manifest.toByteArray(Charsets.UTF_8).size <= PetPackRules.MAX_VALIDATED_BYTES) { "Validated pack is too large" }
        File(directory, "validated.json").writeText(manifest)
    }

    private fun readPack(directory: File, token: String): Pack {
        val manifest = File(directory, "validated.json")
        require(manifest.length() <= PetPackRules.MAX_VALIDATED_BYTES)
        val json = JSONObject(manifest.readText())
        val format = json.optString("format", "dragonbone")
        require(format in setOf("dragonbone", "shimeji"))
        val animations = linkedMapOf<String, List<Frame>>()
        val checked = mutableMapOf<String, File>()
        fun readFrameFile(filename: String): File = checked.getOrPut(filename) {
            require(Regex("frame_[0-9]{1,3}\\.png").matches(filename))
            val file = File(directory, filename)
            require(file.isFile && file.length() <= PetPackRules.MAX_FILE_BYTES)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            require(bounds.outWidth in 1..512 && bounds.outHeight in 1..512)
            file
        }
        val actions = json.getJSONObject("animations")
        for (action in actions.keys()) {
            require(action in PetPackRules.actions)
            val frames = actions.getJSONArray(action)
            require(frames.length() in 1..if (format == "shimeji") PetPackRules.MAX_SHIMEJI_FRAMES else PetPackRules.MAX_FRAMES)
            animations[action] = (0 until frames.length()).map { index ->
                val frame = frames.getJSONObject(index)
                val file = readFrameFile(frame.getString("file"))
                val leftFile = if (frame.has("leftFile")) {
                    require(format == "shimeji") { "Directional images require Shimeji format" }
                    readFrameFile(frame.getString("leftFile"))
                } else null
                val duration = frame.get("durationMs") as Number
                Frame(file, if (format == "shimeji") PetPackRules.playbackDuration(duration) else PetPackRules.duration(duration), leftFile)
            }
        }
        require(animations.containsKey("idle"))
        require(checked.size <= if (format == "shimeji") 256 else 64) { "Too many saved frame images" }
        return Pack(token, text(json, "name", 80, true), text(json, "author", 120, false), text(json, "license", 500, false), animations, format)
    }

    private fun root(context: Context): File = File(context.filesDir, "pet_packs").apply {
        check(isDirectory || mkdir()) { "Could not create private pack directory" }
        check(canonicalFile.parentFile == context.filesDir.canonicalFile) { "Invalid pack root" }
    }
    private fun pointer(context: Context) = AtomicFile(File(root(context), "active"))
    private fun packDirectory(context: Context, token: String): File {
        require(tokenPattern.matches(token)) { "Invalid pack token" }
        val root = root(context).canonicalFile
        return File(root, token).also { require(it.canonicalFile.parentFile == root) { "Invalid pack target" } }
    }
    private fun deletePack(context: Context, token: String) {
        val directory = packDirectory(context, token)
        if (!directory.exists()) return
        // Generated directories contain only generated flat files; never follow nested links or supplied paths.
        directory.listFiles()?.forEach { child ->
            check(child.canonicalFile.parentFile == directory.canonicalFile && child.isFile) { "Unsafe pack cleanup target" }
            check(child.delete()) { "Could not delete pack file" }
        }
        check(directory.delete()) { "Could not delete pack directory" }
    }
    private fun cleanupUnused(context: Context) {
        val keep = setOfNotNull(current?.token, staged?.token, importingToken)
        // Cleanup failure must not turn a committed activation into a reported failure.
        try {
            root(context).listFiles()?.filter { tokenPattern.matches(it.name) && it.name !in keep }?.forEach {
                try { deletePack(context, it.name) } catch (_: Exception) { }
            }
        } catch (_: Exception) { }
    }
}
