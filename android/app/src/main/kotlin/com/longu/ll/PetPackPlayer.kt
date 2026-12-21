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
    private var generation = 0
    private var pack: PetPackStore.Pack? = null
    private var currentAction = ""
    private var frames: List<PetPackStore.Frame> = emptyList()
    private var index = 0
    private var deadline = 0L
    private var pendingKey: String? = null
    private var shownKey: String? = null
    private var closed = false
    private val clock = object : Runnable {
        override fun run() {
            if (closed || frames.isEmpty()) return
            val now = SystemClock.uptimeMillis()
            if (now >= deadline) {
                index = (index + 1) % frames.size
                // Do not catch up by decoding skipped frames after a stalled main thread.
                deadline = now + frames[index].durationMs
                displayFrame()
            }
            handler.postDelayed(this, (deadline - now).coerceAtLeast(1L))
        }
    }

    fun load(value: PetPackStore.Pack?) {
        generation++
        handler.removeCallbacks(clock)
        pack = value
        frames = emptyList()
        currentAction = ""
        pendingKey = null
        shownKey = null
        view.setImageDrawable(null)
        synchronized(cache) {
            // The render thread can still reference the previous drawable for this frame.
            // Drop ownership and let GC reclaim it after ImageView releases it.
            cache.clear()
            cacheBytes = 0
        }
        select("idle")
    }

    fun select(action: String) {
        val value = pack ?: return
        val selected = if (value.animations.containsKey(action)) action else "idle"
        if (selected == currentAction) return
        currentAction = selected
        frames = value.animations.getValue(selected)
        index = 0
        deadline = SystemClock.uptimeMillis() + frames[0].durationMs
        handler.removeCallbacks(clock)
        displayFrame()
        handler.postDelayed(clock, frames[0].durationMs.toLong())
    }

    private fun displayFrame() {
        val frame = frames.getOrNull(index) ?: return
        val key = frame.file.absolutePath
        if (key == shownKey || key == pendingKey) return
        val cached = synchronized(cache) { cache[key] }
        if (cached != null && !cached.isRecycled) {
            view.setImageBitmap(cached)
            shownKey = key
            return
        }
        // At most one decode is outstanding; fast action changes cannot grow an unbounded queue.
        if (pendingKey != null) return
        pendingKey = key
        val requestedGeneration = generation
        try {
            executor.execute {
                val bitmap = try {
                    BitmapFactory.decodeFile(frame.file.absolutePath, BitmapFactory.Options().apply {
                        inPreferredConfig = Bitmap.Config.ARGB_8888
                    })?.let { decoded ->
                        if (decoded.width <= 512 && decoded.height <= 512) decoded
                        else { decoded.recycle(); null }
                    }
                } catch (_: OutOfMemoryError) { null } catch (_: RuntimeException) { null }
                handler.post {
                    if (closed || generation != requestedGeneration) {
                        bitmap?.recycle()
                        return@post
                    }
                    pendingKey = null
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
                    val wanted = frames.getOrNull(index)?.file?.absolutePath
                    if (bitmap != null && wanted == key) {
                        view.setImageBitmap(bitmap)
                        shownKey = key
                    } else if (wanted != key) displayFrame()
                }
            }
        } catch (_: RejectedExecutionException) { pendingKey = null }
    }

    fun close() {
        closed = true
        executor.shutdownNow()
        load(null)
        // Keep decode-result callbacks: each recycles its undelivered bitmap when closed.
    }
}
