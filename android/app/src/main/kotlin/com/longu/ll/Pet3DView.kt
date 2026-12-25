package com.longu.ll

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.widget.ImageView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.Executors

/** Shared presentation for the overlay and Flutter preview. All view state lives on the main thread. */
internal class Pet3DView(context: Context) : ImageView(context) {
    private companion object { val drawings = PetTextureBank() }
    private val main = Handler(Looper.getMainLooper())
    private var session: Session? = null
    private var paused = false
    private var stillOnly = false
    val showing3D get() = session != null

    fun start3D(smoothTurns: Boolean, onFirstFrame: (() -> Unit)? = null, onFailure: () -> Unit) {
        if (session != null) return
        session = Session(smoothTurns, onFirstFrame, onFailure)
        sync()
    }

    fun stop3D() {
        val old = session ?: return
        session = null
        old.close()
    }

    fun pause3D(value: Boolean, still: Boolean = false) {
        if (paused == value && stillOnly == still) return
        paused = value
        stillOnly = still
        sync()
    }

    fun pose3D(action: String, yaw: Double, phase: Double = -1.0, restart: Boolean = false) {
        session?.pose(action, yaw, phase, restart)
    }

    override fun onAttachedToWindow() { super.onAttachedToWindow(); sync() }
    override fun onDetachedFromWindow() { session?.setActive(false); super.onDetachedFromWindow() }
    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        sync()
    }
    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        sync()
    }
    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        sync()
    }

    private fun sync() {
        session?.setActive((!paused || stillOnly) && isAttachedToWindow && isShown && windowVisibility == VISIBLE &&
            width > 0 && height > 0, stillOnly)
    }

    private inner class Session(
        smoothTurns: Boolean,
        var onFirstFrame: (() -> Unit)?,
        val onFailure: () -> Unit,
    ) : Runnable {
        private val worker = Executors.newSingleThreadExecutor()
        private val assets = context.applicationContext.assets
        private var mesh: PetMesh3D? = null // Worker-owned, including the reusable render buffer.
        private var active = false
        private var still = false
        private var inFlight = false
        private var generation = 0L
        private var queuedAt = Long.MAX_VALUE
        private var lastStart = -1000L
        private val clock = PetPoseClock3D(smoothTurns)

        fun setActive(value: Boolean, singleFrame: Boolean = false) {
            if (value == active && still == singleFrame) return
            active = value
            still = singleFrame
            generation++
            clock.pause()
            if (active) schedule(true) else cancelTimer()
        }

        fun pose(next: String, angle: Double, gait: Double, restart: Boolean) {
            val turning = clock.targetYaw != angle
            val changed = clock.select(next, angle, gait, restart)
            if (changed) generation++
            if (changed || turning) schedule(true)
        }

        private fun cancelTimer() {
            if (queuedAt != Long.MAX_VALUE) main.removeCallbacks(this)
            queuedAt = Long.MAX_VALUE
        }

        private fun schedule(prompt: Boolean) {
            if (!active || inFlight) return
            val interval = clock.frameInterval(prompt, still) ?: return
            val due = maxOf(SystemClock.uptimeMillis(), lastStart + interval)
            if (due >= queuedAt) return
            cancelTimer()
            queuedAt = due
            main.postAtTime(this, due)
        }

        override fun run() {
            queuedAt = Long.MAX_VALUE
            if (!active || inFlight) return
            val now = SystemClock.uptimeMillis()
            clock.sample(now)
            lastStart = now
            val size = minOf(width, height).coerceIn(64, 384)
            val token = generation
            val pose = clock.action
            val time = if (still) 0.0 else clock.seconds
            val gait = clock.phase
            val angle = clock.yaw
            inFlight = true
            worker.execute {
                val image = try {
                    val renderer = mesh ?: drawings.newMesh(::texture).also { mesh = it }
                    val pixels = renderer.render(size, pose, time, gait, angle)
                    // Copy once: Android's render thread can still be using a previous drawable.
                    Bitmap.createBitmap(pixels, size, size, Bitmap.Config.ARGB_8888)
                } catch (_: OutOfMemoryError) { null } catch (_: Exception) { null }
                main.post {
                    inFlight = false
                    if (session !== this) {
                        image?.recycle()
                    } else if (image == null) {
                        stop3D()
                        onFailure()
                    } else if (!active || token != generation) {
                        image.recycle() // Never passed to the view.
                        schedule(true)
                    } else {
                        setImageBitmap(image)
                        onFirstFrame?.invoke()
                        onFirstFrame = null
                        schedule(false)
                    }
                }
            }
        }

        private fun texture(name: String): PetTexture {
            val bitmap = assets.open("flutter_assets/assets/pets/dafeiyu/$name.png").use {
                requireNotNull(BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply {
                    inScaled = false
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                }))
            }
            try {
                val w = bitmap.width
                val h = bitmap.height
                val pixels = IntArray(w * h)
                bitmap.getPixels(pixels, 0, w, 0, 0, w, h)
                return PetTexture(w, h, pixels)
            } finally { bitmap.recycle() }
        }

        fun close() {
            setActive(false)
            worker.shutdownNow()
        }
    }
}

internal class Pet3DViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    companion object { const val TYPE = "com.longu.ll/pet3d" }

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        Pet3DPreview(context, MethodChannel(messenger, "$TYPE/$viewId"), args)
}

/** Preview requests are local poses, never calls into the persisted interaction counters. */
private class Pet3DPreview(context: Context, private val channel: MethodChannel, args: Any?) : PlatformView {
    private val image = Pet3DView(context).apply { scaleType = ImageView.ScaleType.FIT_CENTER }
    private val main = Handler(Looper.getMainLooper())
    private var sequence: Long? = null
    private var yaw = 0.0
    private var action = "idle"
    private var paused = false
    private var still = false
    private var flutterDetached = false
    private var listening = false
    private var ready = false
    private val finish = Runnable {
        action = "idle"
        image.pose3D(action, yaw)
    }

    init {
        // A creation acknowledgement isn't a frame. Dart keeps its still image until
        // the first bitmap is installed, including when the view starts off-screen.
        image.start3D(smoothTurns = false, onFirstFrame = {
            ready = true
            if (listening) channel.invokeMethod("ready", null)
        }) {
            main.removeCallbacks(finish)
            if (listening) channel.invokeMethod("unavailable", null)
        }
        update(args)
        channel.setMethodCallHandler { call, result ->
            if (call.method != "update") {
                result.notImplemented()
            } else {
                listening = true
                // The first frame (or failure) may already have arrived before Dart attached.
                result.success(when {
                    !update(call.arguments) -> false
                    ready -> true
                    else -> "pending"
                })
            }
        }
    }

    private fun update(value: Any?): Boolean {
        if (!image.showing3D || value !is Map<*, *>) return false
        val angle = (value["yaw"] as? Number)?.toDouble() ?: return false
        if (!angle.isFinite()) return false
        val id = (value["sequence"] as? Number)?.toLong() ?: return false
        val next = value["action"] as? String ?: return false
        if (next != "idle" && next != "drag" && next != "pet" && next != "play" && next != "feed") return false
        paused = value["paused"] as? Boolean ?: return false
        still = paused && value["still"] == true
        yaw = angle % 360.0
        val restart = id != sequence
        if (restart || next == "drag" || next == "idle") {
            sequence = id
            action = next
            main.removeCallbacks(finish)
            if (next != "idle" && next != "drag") main.postDelayed(finish, 1500L)
        }
        image.pause3D(paused || flutterDetached, still && !flutterDetached)
        image.pose3D(action, yaw, restart = restart)
        return true
    }

    override fun getView(): View = image
    override fun onFlutterViewDetached() { flutterDetached = true; image.pause3D(true) }
    override fun onFlutterViewAttached(flutterView: View) { flutterDetached = false; image.pause3D(paused, still) }
    override fun dispose() {
        channel.setMethodCallHandler(null)
        main.removeCallbacks(finish)
        image.stop3D()
        image.setImageDrawable(null)
    }
}
