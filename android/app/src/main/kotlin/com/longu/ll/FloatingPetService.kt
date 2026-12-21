package com.longu.ll

import android.app.Service
import android.content.Intent
import android.content.res.Configuration
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import kotlin.math.abs
import kotlin.random.Random

/** A small, local movement engine. No scripts or external character code are executed. */
class FloatingPetService : Service() {
    private lateinit var windowManager: WindowManager
    private val handler = Handler(Looper.getMainLooper())
    private var petView: ImageView? = null
    private var petParams: WindowManager.LayoutParams? = null
    private var menuView: View? = null
    private var freeMovement = true
    private var longPressMenu = false
    private var touching = false
    private var destroyed = false
    private var mode = "idle"
    private var positionX = 0f
    private var positionY = 0f
    private var velocityX = 0f
    private var velocityY = 0f
    private var facing = 1f
    private var lastFrame = 0L
    private var nextDecision = 0L
    private var permissionCheck = 0L
    private var pendingTap: Runnable? = null
    private var velocityTracker: VelocityTracker? = null
    private var packPlayer: PetPackPlayer? = null
    private var draggingPet = false
    private var interactionAction = ""
    private var interactionUntil = 0L

    private val frame = object : Runnable {
        override fun run() {
            if (destroyed || petView == null) return
            val now = SystemClock.uptimeMillis()
            if (now >= permissionCheck) {
                permissionCheck = now + 1000L
                if (!overlayAllowed()) { stopSafely(); return }
            }
            val dt = ((now - lastFrame).coerceIn(1L, 50L)) / 1000f
            lastFrame = now
            if (freeMovement && !touching && menuView == null) advanceMovement(now, dt)
            updateAnimation(now)
            val params = petParams
            val resting = mode == "idle" && params != null && positionY >= maxY(params.height) && abs(velocityY) < 1f
            val delay = if (!freeMovement || touching || menuView != null || resting) 250L else 33L
            if (!destroyed) handler.postDelayed(this, delay)
        }
    }

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        try {
            if (!overlayAllowed()) { stopSafely(); return }
            showPet()
            instance = this
            running = true
            lastFrame = SystemClock.uptimeMillis()
            nextDecision = lastFrame + 1400L
            handler.post(frame)
        } catch (_: RuntimeException) {
            stopSafely()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_NOT_STICKY

    private fun overlayAllowed(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)

    private fun showPet() {
        val state = PetAppearanceStore.state(this, false)
        freeMovement = state["freeMovement"] == true
        longPressMenu = state["longPressMenu"] == true
        val size = dp(state["size"] as? Int ?: 80)
        val view = ImageView(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            contentDescription = "龙骨宠物：单击摸摸，双击玩耍"
        }
        applyImage(view, state)
        val params = WindowManager.LayoutParams(
            size, size, overlayType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.LEFT
            x = (state["positionX"] as? Int ?: dp(24)).coerceIn(0, maxX(size))
            y = (state["positionY"] as? Int ?: dp(180)).coerceIn(0, maxY(size))
        }
        positionX = params.x.toFloat()
        positionY = params.y.toFloat()
        installTouchHandler(view, params)
        windowManager.addView(view, params)
        petView = view
        petParams = params
    }

    private fun applyImage(view: ImageView, state: Map<String, Any?>) {
        val player = packPlayer ?: PetPackPlayer(view).also { packPlayer = it }
        val pack = PetPackStore.active(this)
        player.load(pack)
        if (pack == null) {
            val bytes = state["imageBytes"] as? ByteArray
            view.setImageBitmap(bytes?.let { BitmapFactory.decodeByteArray(it, 0, it.size) })
        }
        view.scaleType = if (state["fit"] == "cover") ImageView.ScaleType.CENTER_CROP else ImageView.ScaleType.FIT_CENTER
        view.clipToOutline = true
    }

    private fun installTouchHandler(view: ImageView, params: WindowManager.LayoutParams) {
        var downRawX = 0f
        var downRawY = 0f
        var downX = 0
        var downY = 0
        var dragging = false
        var held = false
        var secondTap = false
        val slop = ViewConfiguration.get(this).scaledTouchSlop
        val longPress = Runnable {
            if (!dragging && longPressMenu && touching) {
                held = true
                pendingTap?.let { handler.removeCallbacks(it) }
                pendingTap = null
                showMenu(params)
            }
        }
        view.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    touching = true
                    downRawX = event.rawX
                    downRawY = event.rawY
                    downX = params.x
                    downY = params.y
                    dragging = false
                    draggingPet = false
                    held = false
                    secondTap = pendingTap != null
                    pendingTap?.let { handler.removeCallbacks(it) }
                    pendingTap = null
                    velocityTracker?.recycle()
                    velocityTracker = VelocityTracker.obtain()
                    trackRawMovement(event)
                    handler.postDelayed(longPress, ViewConfiguration.getLongPressTimeout().toLong())
                }
                MotionEvent.ACTION_MOVE -> {
                    trackRawMovement(event)
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging && dx * dx + dy * dy > slop * slop) {
                        dragging = true
                        draggingPet = true
                        updateAnimation(SystemClock.uptimeMillis())
                        handler.removeCallbacks(longPress)
                        removeMenu()
                    }
                    if (dragging) {
                        positionX = (downX + dx).coerceIn(0f, maxX(params.width).toFloat())
                        positionY = (downY + dy).coerceIn(0f, maxY(params.height).toFloat())
                        updatePosition()
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    handler.removeCallbacks(longPress)
                    touching = false
                    draggingPet = false
                    if (dragging) {
                        trackRawMovement(event)
                        velocityTracker?.computeCurrentVelocity(1000, dp(1200).toFloat())
                        velocityX = if (freeMovement) velocityTracker?.xVelocity ?: 0f else 0f
                        velocityY = if (freeMovement) velocityTracker?.yVelocity ?: 0f else 0f
                        mode = "jump"
                        nextDecision = SystemClock.uptimeMillis() + 1500L
                        savePosition()
                    } else if (!held && event.actionMasked == MotionEvent.ACTION_UP) {
                        if (secondTap) interact("play") else scheduleSingleTap()
                    }
                    velocityTracker?.recycle()
                    velocityTracker = null
                    updateAnimation(SystemClock.uptimeMillis())
                }
            }
            true
        }
    }

    private fun scheduleSingleTap() {
        val tap = Runnable { pendingTap = null; interact("pet") }
        pendingTap = tap
        handler.postDelayed(tap, ViewConfiguration.getDoubleTapTimeout().toLong())
    }

    private fun trackRawMovement(event: MotionEvent) {
        val rawEvent = MotionEvent.obtain(event)
        rawEvent.offsetLocation(event.rawX - event.x, event.rawY - event.y)
        velocityTracker?.addMovement(rawEvent)
        rawEvent.recycle()
    }

    private fun interact(action: String) {
        val state = PetAppearanceStore.interact(this, action)
        animateInteraction(action, state["message"] as? String ?: "")
    }

    private fun advanceMovement(now: Long, dt: Float) {
        val params = petParams ?: return
        val floor = maxY(params.height).toFloat()
        if (now >= nextDecision) {
            mode = listOf("idle", "walk", "jump", "fly").random()
            val direction = if (Random.nextBoolean()) 1f else -1f
            velocityX = when (mode) {
                "idle" -> 0f
                "walk" -> dp(34) * direction
                "jump" -> dp(75) * direction
                else -> dp(95) * direction
            }
            velocityY = when (mode) {
                "jump" -> -dp(340).toFloat()
                "fly" -> -dp(100).toFloat()
                else -> velocityY.coerceAtLeast(0f)
            }
            nextDecision = now + Random.nextLong(1600L, 3600L)
        }
        if (mode == "fly") {
            if (positionY < dp(20)) velocityY = dp(80).toFloat()
            if (positionY > floor * 0.75f) velocityY = -dp(95).toFloat()
        } else if (positionY < floor || velocityY < 0) {
            velocityY += dp(720) * dt
        }
        positionX += velocityX * dt
        positionY += velocityY * dt
        val right = maxX(params.width).toFloat()
        if (positionX <= 0f || positionX >= right) velocityX = -velocityX
        positionX = positionX.coerceIn(0f, right)
        if (positionY >= floor) {
            positionY = floor
            velocityY = 0f
            if (mode == "jump") { mode = "idle"; velocityX = 0f; savePosition() }
        }
        if (positionY <= 0f) { positionY = 0f; velocityY = abs(velocityY) }
        if (abs(velocityX) > 1f) facing = if (velocityX >= 0f) 1f else -1f
        petView?.scaleX = facing * abs(petView?.scaleX ?: 1f)
        updatePosition()
    }

    private fun updatePosition() {
        val view = petView ?: return
        val params = petParams ?: return
        positionX = positionX.coerceIn(0f, maxX(params.width).toFloat())
        positionY = positionY.coerceIn(0f, maxY(params.height).toFloat())
        params.x = positionX.toInt()
        params.y = positionY.toInt()
        try { windowManager.updateViewLayout(view, params) } catch (_: RuntimeException) { stopSafely() }
    }

    private fun showMenu(params: WindowManager.LayoutParams) {
        removeMenu()
        val menu = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
            elevation = dp(8).toFloat()
        }
        listOf("摸摸", "喂食", "和我聊天", "关闭").forEach { label ->
            val item = TextView(this).apply {
                text = label
                textSize = 16f
                setTextColor(Color.DKGRAY)
                setPadding(dp(16), dp(10), dp(16), dp(10))
                setOnClickListener {
                    removeMenu()
                    when (label) {
                        "摸摸" -> interact("pet")
                        "喂食" -> interact("feed")
                        "和我聊天" -> try {
                            MainActivity.requestChat()
                            startActivity(Intent(this@FloatingPetService, MainActivity::class.java).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                                putExtra("openChat", true)
                            })
                        } catch (_: RuntimeException) {
                            Toast.makeText(this@FloatingPetService, "暂时无法打开聊天", Toast.LENGTH_SHORT).show()
                        }
                        "关闭" -> stopSafely()
                    }
                }
            }
            menu.addView(item, LinearLayout.LayoutParams(dp(132), LinearLayout.LayoutParams.WRAP_CONTENT))
        }
        menu.setOnTouchListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_OUTSIDE) { removeMenu(); true } else false
        }
        val menuParams = WindowManager.LayoutParams(
            dp(132), WindowManager.LayoutParams.WRAP_CONTENT, overlayType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.LEFT
            x = params.x.coerceIn(0, maxX(dp(132)))
            y = (params.y + params.height).coerceIn(0, maxY(dp(200)))
        }
        try {
            windowManager.addView(menu, menuParams)
            menuView = menu
        } catch (_: RuntimeException) { stopSafely() }
    }

    private fun removeMenu() {
        menuView?.let { try { windowManager.removeView(it) } catch (_: RuntimeException) {} }
        menuView = null
    }

    private fun refreshAppearance() {
        if (destroyed) return
        val view = petView ?: return
        val state = PetAppearanceStore.state(this, true)
        freeMovement = state["freeMovement"] == true
        longPressMenu = state["longPressMenu"] == true
        if (!longPressMenu) removeMenu()
        applyImage(view, state)
        petParams?.let {
            val size = dp(state["size"] as? Int ?: 80)
            it.width = size
            it.height = size
        }
        updatePosition()
    }

    private fun animateInteraction(action: String, message: String) {
        if (destroyed) return
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        val view = petView ?: return
        interactionAction = action
        interactionUntil = SystemClock.uptimeMillis() + 1600L
        updateAnimation(SystemClock.uptimeMillis())
        view.animate().cancel()
        view.animate().scaleX(facing * 0.86f).scaleY(0.86f).setDuration(90L).withEndAction {
            if (!destroyed) view.animate().scaleX(facing).scaleY(1f).setDuration(140L).start()
        }.start()
        if (action == "play" && freeMovement) {
            mode = if (Random.nextBoolean()) "jump" else "fly"
            velocityY = -dp(360).toFloat()
            velocityX = dp(100) * facing
            nextDecision = SystemClock.uptimeMillis() + 1800L
        }
    }

    private fun updateAnimation(now: Long) {
        val action = when {
            draggingPet -> "drag"
            now < interactionUntil -> interactionAction
            mode != "fly" && velocityY > 1f && positionY < (petParams?.let { maxY(it.height) } ?: 0) -> "fall"
            touching || !freeMovement -> "idle"
            else -> mode
        }
        packPlayer?.select(action)
    }

    private fun savePosition() { PetAppearanceStore.savePosition(this, positionX.toInt(), positionY.toInt()) }
    private fun maxX(width: Int): Int = (resources.displayMetrics.widthPixels - width).coerceAtLeast(0)
    private fun maxY(height: Int): Int = (resources.displayMetrics.heightPixels - height).coerceAtLeast(0)
    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
    private fun overlayType(): Int = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
    } else {
        @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
    }

    private fun stopSafely() { running = false; cleanup(); stopSelf() }

    private fun cleanup() {
        if (destroyed) return
        destroyed = true
        handler.removeCallbacksAndMessages(null)
        velocityTracker?.recycle()
        velocityTracker = null
        petView?.animate()?.cancel()
        packPlayer?.close()
        packPlayer = null
        if (petParams != null) savePosition()
        removeMenu()
        petView?.let { try { windowManager.removeViewImmediate(it) } catch (_: RuntimeException) {} }
        petView = null
        petParams = null
        if (instance === this) instance = null
        running = false
    }

    override fun onDestroy() { cleanup(); super.onDestroy() }
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        removeMenu()
        updatePosition()
    }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        @Volatile private var running = false
        private var instance: FloatingPetService? = null
        val isRunning: Boolean get() = running && instance?.overlayAllowed() == true

        fun refreshAppearanceIfRunning() { instance?.refreshAppearance() }
        // Channel interactions have already persisted the counter/message before this visual feedback.
        fun showInteraction(action: String) {
            instance?.let { service ->
                val state = PetAppearanceStore.state(service, isRunning)
                service.animateInteraction(action, state["message"] as? String ?: "")
            }
        }
    }
}
