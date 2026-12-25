package com.longu.ll

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.widget.ImageView
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/** Independent frame clock; disk IO and bitmap decoding run off the overlay's main thread. */
internal class PetPackPlayer(private val view: ImageView) {
    private val handler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val cache = LinkedHashMap<String, Bitmap>(16, 0.75f, true)
    private var cacheBytes = 0
    private val playback = PetAnimationClock()
    private var pack: PetPackStore.Pack? = null
    private val frames get() = pack?.animations?.get(playback.action).orEmpty()
    private val currentFile get() = frames.getOrNull(playback.index)?.let {
        if (playback.facingLeft) it.leftFile ?: it.file else it.file
    }
    private var shownKey: String? = null
    private var closed = false
    private val clock = object : Runnable {
        override fun run() {
            val now = SystemClock.uptimeMillis()
            if (playback.tick(now)) displayFrame()
            playback.delay(now)?.let { handler.postDelayed(this, it) }
        }
    }

    fun load(value: PetPackStore.Pack?) {
        if (closed) return
        handler.removeCallbacks(clock)
        pack = value
        playback.load(value?.animations?.mapValues { (_, frames) -> frames.map { it.durationMs } }.orEmpty(),
            SystemClock.uptimeMillis())
        // Keep a visible frame while the new pack's first frame is being decoded.
        clearImage(clearDrawable = value == null)
        startClock()
    }

    private fun clearImage(clearDrawable: Boolean = true) {
        shownKey = null
        if (clearDrawable) view.setImageDrawable(null)
        synchronized(cache) {
            // The render thread can still reference the previous drawable for this frame.
            // Drop ownership and let GC reclaim it after ImageView releases it.
            cache.clear()
            cacheBytes = 0
        }
    }

    fun select(action: String, now: Long, phase: Double = -1.0) {
        val hadNoTimer = playback.distanceDriven
        if (!playback.select(action, now, phase)) return
        if (hadNoTimer && playback.distanceDriven) displayFrame() else startClock()
    }

    fun setPaused(paused: Boolean) {
        if (playback.setPaused(paused, SystemClock.uptimeMillis())) startClock()
    }

    fun setFacing(facing: Float) {
        if (!playback.setFacing(facing < 0f)) return
        // Keep the previous drawable until the replacement is ready. Clearing it here caused
        // invisible pets on slow storage or with frequent turns. Cached frames still swap now.
        displayFrame()
    }

    private fun startClock() {
        handler.removeCallbacks(clock)
        if (!playback.active) return
        displayFrame()
        playback.delay(SystemClock.uptimeMillis())?.let { handler.postDelayed(clock, it) }
    }

    private fun displayFrame() {
        if (!playback.active) return
        val file = currentFile ?: return
        val key = file.absolutePath
        if (key == shownKey) return
        val cached = synchronized(cache) { cache[key] }
        if (cached != null && !cached.isRecycled) {
            view.setImageBitmap(cached)
            shownKey = key
            return
        }
        // At most one decode is outstanding; fast action changes cannot grow an unbounded queue.
        val requestedGeneration = playback.beginDecode() ?: return
        try {
            executor.execute {
                val bitmap = try {
                    BitmapFactory.decodeFile(file.absolutePath, BitmapFactory.Options().apply {
                        inPreferredConfig = Bitmap.Config.ARGB_8888
                    })?.let { decoded ->
                        if (decoded.width <= 512 && decoded.height <= 512) decoded
                        else { decoded.recycle(); null }
                    }
                } catch (_: OutOfMemoryError) { null } catch (_: RuntimeException) { null }
                handler.post {
                    if (!playback.finishDecode(requestedGeneration)) {
                        bitmap?.recycle()
                        // The old task has released the only decode slot. Respect paused/closed state.
                        displayFrame()
                        return@post
                    }
                    if (bitmap != null) {
                        synchronized(cache) {
                            cache.put(key, bitmap)?.let { cacheBytes -= it.allocationByteCount }
                            cacheBytes += bitmap.allocationByteCount
                            while (cache.size > 10 || cacheBytes > 10 * 1024 * 1024) {
                                val iterator = cache.entries.iterator()
                                val oldest = iterator.next()
                                cacheBytes -= oldest.value.allocationByteCount
                                iterator.remove()
                                // ImageView may still draw an evicted frame; GC reclaims it after replacement.
                            }
                        }
                    }
                    val wanted = currentFile?.absolutePath
                    if (bitmap != null) {
                        // This generation still matches the pack/action/facing. Show useful pixels
                        // even if the clock advanced during IO; chasing only the newest frame can
                        // otherwise starve forever when decoding takes longer than a frame.
                        view.setImageBitmap(bitmap)
                        shownKey = key
                    }
                    if (wanted != key) displayFrame()
                }
            }
        } catch (_: RejectedExecutionException) { playback.finishDecode(requestedGeneration) }
    }

    fun close() {
        if (closed) return
        closed = true
        playback.close()
        handler.removeCallbacks(clock)
        executor.shutdownNow()
        pack = null
        clearImage()
        // Keep decode-result callbacks: each recycles its undelivered bitmap when closed.
    }
}
