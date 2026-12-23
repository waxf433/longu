package com.longu.ll

import android.app.Service
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.view.Gravity
import android.view.Choreographer
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.WindowInsets
import android.util.DisplayMetrics
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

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
    private var velocityY = 0f
    private var facing = 1f
    private val motion = PetMotionEngine()
    private val pacer = PetFramePacer()
    private lateinit var choreographer: Choreographer
    private var framePosted = false
    private var frameRate = 60
    private var screenOn = true
    private var receiverRegistered = false
    private var idleSince = 0L
    private var imageInitialized = false
    private var imageToken: String? = null
    private var imageBytes: ByteArray? = null
    private var pendingTap: Runnable? = null
    private var velocityTracker: VelocityTracker? = null
    private var packPlayer: PetPackPlayer? = null
    private var draggingPet = false
    private var interactionAction = ""
    private var interactionUntil = 0L
    private var displayArea = 0 to 0
    private var displayLeft = 0

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            screenOn = intent?.action != Intent.ACTION_SCREEN_OFF
            syncFrames()
        }
    }

    private val maintenance = object : Runnable {
        override fun run() {
            if (destroyed || petView == null) return
            val now = SystemClock.uptimeMillis()
            if (!overlayAllowed()) { stopSafely(); return }
            if (canMove() && motion.resting) {
                if (idleSince != 0L) motion.wakeResting((now - idleSince) / 1000.0)
                idleSince = now
            } else idleSince = 0L
            updateAnimation(now)
            syncFrames()
            if (!destroyed) handler.postDelayed(this, 500L)
        }
    }

    private val frame = Choreographer.FrameCallback { time ->
        framePosted = false
        if (!destroyed && canMove() && !motion.resting) {
            pacer.configure(frameRate, displayHz())
            pacer.frame(time)?.let { dt ->
                motion.advance(dt)
                copyMotion()
                renderMotion()
                updateAnimation(SystemClock.uptimeMillis())
            }
        }
        syncFrames()
    }

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        choreographer = Choreographer.getInstance()
        displayArea = displaySize()
        screenOn = (getSystemService(POWER_SERVICE) as PowerManager).isInteractive
        try {
            if (PetAppearanceStore.isManuallyClosed(this)) { stopSafely(); return }
            if (!overlayAllowed()) { stopSafely(); return }
            promoteToForeground()
            showPet()
            instance = this
            running = true
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            else registerReceiver(screenReceiver, filter)
            receiverRegistered = true
            handler.post(maintenance)
            syncFrames()
        } catch (_: RuntimeException) {
            stopSafely()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            PetAppearanceStore.setManuallyClosed(this, true)
            stopSafely()
            return START_NOT_STICKY
        }
        return if (destroyed) START_NOT_STICKY else START_STICKY
    }

    private fun promoteToForeground() {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(NOTIFICATION_CHANNEL, "悬浮桌宠", NotificationManager.IMPORTANCE_LOW).apply {
                description = "桌宠运行状态与关闭入口"
                setShowBadge(false)
            })
        }
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 1, Intent(this, FloatingPetService::class.java).apply {
            action = ACTION_STOP
        }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, NOTIFICATION_CHANNEL) else Notification.Builder(this)
        val notification = builder.setSmallIcon(android.R.drawable.ic_menu_view)
            .setContentTitle("龙骨桌宠正在活动")
            .setContentText("点此返回龙骨，可随时关闭桌宠")
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, "关闭桌宠", stop).build()).build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(NOTIFICATION_ID, notification)
    }

    private fun overlayAllowed(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)

    private fun showPet() {
        val state = PetAppearanceStore.state(this, false)
        freeMovement = state["freeMovement"] == true
        longPressMenu = state["longPressMenu"] == true
        frameRate = (state["frameRate"] as? Int ?: 60).coerceIn(15, 120)
        val size = dp(state["size"] as? Int ?: 80)
        val view = ImageView(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            contentDescription = "龙骨宠物：单击摸摸，双击玩耍"
        }
        applyTransform(view, size, size)
        applyImage(view, state)
        val params = WindowManager.LayoutParams(
            size, size, overlayType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.LEFT
            if (Build.VERSION.SDK_INT >= 30) setFitInsetsTypes(0)
            if (Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            x = (state["positionX"] as? Int ?: dp(24)).coerceIn(displayLeft, maxX(size))
            y = (state["positionY"] as? Int ?: dp(180)).coerceIn(0, maxY(size))
            // A request only: the compositor/display may keep a lower actual refresh rate.
            preferredRefreshRate = frameRate.toFloat()
        }
        positionX = params.x.toFloat()
        positionY = params.y.toFloat()
        installTouchHandler(view, params)
        windowManager.addView(view, params)
        petView = view
        petParams = params
        updateBounds()
        motion.place((positionX - displayLeft) / density(), positionY / density())
    }

    private fun applyImage(view: ImageView, state: Map<String, Any?>) {
        val player = packPlayer ?: PetPackPlayer(view).also { packPlayer = it }
        // Initialize pause before load: a service created while screen-off must not start decoding.
        player.setPaused(destroyed || !screenOn)
        player.setFacing(facing)
        val pack = PetPackStore.active(this) ?: if (state["usingDefaultImage"] == true) {
            try { BuiltinPetStore.pack(this) } catch (_: Exception) { null }
        } else null
        val bytes = if (pack == null) state["imageBytes"] as? ByteArray else null
        val changed = !imageInitialized || pack?.token != imageToken ||
            (pack == null && !(bytes?.contentEquals(imageBytes) ?: (imageBytes == null)))
        if (changed) {
            if (view.drawable == null && pack != null) {
                // A visible baseline while the first asynchronous frame is loading.
                try {
                    assets.open("flutter_assets/assets/pets/dafeiyu/front.png").use { view.setImageBitmap(BitmapFactory.decodeStream(it)) }
                } catch (_: Exception) { view.setImageResource(android.R.drawable.ic_menu_view) }
            }
            player.load(pack)
            if (pack == null) view.setImageBitmap(bytes?.let { BitmapFactory.decodeByteArray(it, 0, it.size) })
            imageInitialized = true
            imageToken = pack?.token
            imageBytes = bytes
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
                    syncFrames()
                    downRawX = event.rawX
                    downRawY = event.rawY
                    downX = positionX.toInt()
                    downY = positionY.toInt()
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
                        positionX = (downX + dx).coerceIn(displayLeft.toFloat(), maxX(params.width).toFloat())
                        positionY = (downY + dy).coerceIn(0f, maxY(params.height).toFloat())
                        motion.place((positionX - displayLeft) / density(), positionY / density())
                        updatePosition()
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    handler.removeCallbacks(longPress)
                    touching = false
                    draggingPet = false
                    if (dragging) {
                        trackRawMovement(event)
                        val cancelled = event.actionMasked == MotionEvent.ACTION_CANCEL || !freeMovement
                        if (!cancelled) velocityTracker?.computeCurrentVelocity(1000, dp(1400).toFloat())
                        motion.release(
                            (velocityTracker?.xVelocity ?: 0f) / density(),
                            (velocityTracker?.yVelocity ?: 0f) / density(), cancelled
                        )
                        if (!cancelled && event.actionMasked == MotionEvent.ACTION_UP) {
                            // A short drag placement near an edge becomes an attachment;
                            // deliberate outward throws retain their ballistic release.
                            motion.attachToNearbyEdge()
                        }
                        copyMotion()
                        savePosition()
                    } else if (!held && event.actionMasked == MotionEvent.ACTION_UP) {
                        if (secondTap) interact("play") else scheduleSingleTap()
                    }
                    velocityTracker?.recycle()
                    velocityTracker = null
                    updateAnimation(SystemClock.uptimeMillis())
                    syncFrames()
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

    private fun canMove() = !destroyed && screenOn && freeMovement && !touching && menuView == null

    private fun syncFrames() {
        // Sprite playback is independent of movement, touch, menus and the free-movement setting.
        packPlayer?.setPaused(destroyed || !screenOn)
        if (destroyed) return
        val active = canMove() && !motion.resting && petView != null
        if (!active) {
            if (framePosted) choreographer.removeFrameCallback(frame)
            framePosted = false
            pacer.reset()
            motion.pause()
            if (canMove() && motion.resting) {
                if (idleSince == 0L) idleSince = SystemClock.uptimeMillis()
            } else idleSince = 0L
        } else if (!framePosted) {
            idleSince = 0L
            framePosted = true
            choreographer.postFrameCallback(frame)
        }
    }

    private fun density() = resources.displayMetrics.density.coerceAtLeast(0.1f)
    @Suppress("DEPRECATION")
    private fun displayHz(): Float = windowManager.defaultDisplay.refreshRate.let {
        if (it.isFinite() && it >= 1f) it else 60f
    }

    private fun updateBounds() {
        displayArea = displaySize()
        petParams?.let { motion.setBounds((maxX(it.width) - displayLeft) / density(), maxY(it.height) / density()) }
    }

    private fun copyMotion() {
        positionX = displayLeft + motion.x * density()
        positionY = motion.y * density()
        velocityY = motion.vy * density()
        facing = motion.facing
        mode = motion.mode
    }

    private fun renderMotion() {
        packPlayer?.setFacing(facing)
        petView?.let { view ->
            petParams?.let { applyTransform(view, it.width, it.height) }
        }
        updatePosition()
    }

    private fun applyTransform(view: ImageView, width: Int, height: Int) {
        val transform = PetSpriteTransform.of(width, height, facing, motion.squash)
        // Setting pivotY alone locks Android's default pivotX at zero before first layout.
        // A left turn would then reflect every pixel outside this separately clipped window.
        // Avoid rewriting unchanged render properties on every Choreographer tick.
        if (view.pivotX != transform.pivotX) view.pivotX = transform.pivotX
        if (view.pivotY != transform.pivotY) view.pivotY = transform.pivotY
        if (view.scaleX != transform.scaleX) view.scaleX = transform.scaleX
        if (view.scaleY != transform.scaleY) view.scaleY = transform.scaleY
    }

    private fun updatePosition() {
        val view = petView ?: return
        val params = petParams ?: return
        positionX = positionX.coerceIn(displayLeft.toFloat(), maxX(params.width).toFloat())
        positionY = positionY.coerceIn(0f, maxY(params.height).toFloat())
        val x = positionX.toInt()
        val y = positionY.toInt()
        val translationX = positionX - x
        val translationY = positionY - y
        if (view.translationX != translationX) view.translationX = translationX
        if (view.translationY != translationY) view.translationY = translationY
        if (params.x != x || params.y != y) {
            params.x = x
            params.y = y
            try { windowManager.updateViewLayout(view, params) } catch (_: RuntimeException) { stopSafely() }
        }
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
                        "关闭" -> {
                            PetAppearanceStore.setManuallyClosed(this@FloatingPetService, true)
                            stopSafely()
                        }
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
            syncFrames()
        } catch (_: RuntimeException) { stopSafely() }
    }

    private fun removeMenu() {
        menuView?.let { try { windowManager.removeView(it) } catch (_: RuntimeException) {} }
        menuView = null
        syncFrames()
    }

    private fun refreshAppearance() {
        if (destroyed) return
        val view = petView ?: return
        val state = PetAppearanceStore.state(this, true)
        view.animate().cancel()
        freeMovement = state["freeMovement"] == true
        longPressMenu = state["longPressMenu"] == true
        frameRate = (state["frameRate"] as? Int ?: 60).coerceIn(15, 120)
        if (!longPressMenu) removeMenu()
        applyImage(view, state)
        petParams?.let {
            val size = dp(state["size"] as? Int ?: 80)
            it.width = size
            it.height = size
            it.preferredRefreshRate = frameRate.toFloat()
            applyTransform(view, size, size)
            try { windowManager.updateViewLayout(view, it) } catch (_: RuntimeException) { stopSafely() }
        }
        updateBounds()
        copyMotion()
        renderMotion()
        pacer.reset()
        updateAnimation(SystemClock.uptimeMillis())
        syncFrames()
    }

    private fun animateInteraction(action: String, message: String) {
        if (destroyed) return
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        val view = petView ?: return
        interactionAction = action
        interactionUntil = SystemClock.uptimeMillis() + 1600L
        if (action == "play" && freeMovement) {
            motion.play()
            copyMotion()
        }
        updateAnimation(SystemClock.uptimeMillis())
        view.animate().cancel()
        if (!canMove() || motion.resting) {
            view.animate().scaleX(facing * 0.86f).scaleY(0.86f).setDuration(90L).withEndAction {
                if (!destroyed) view.animate().scaleX(facing).scaleY(1f).setDuration(140L).start()
            }.start()
        }
        syncFrames()
    }

    private fun updateAnimation(now: Long) {
        val action = when {
            draggingPet -> "drag"
            now < interactionUntil -> interactionAction
            (mode == "climb" || mode == "ceiling") && !touching && freeMovement -> "climb"
            mode != "fly" && velocityY > 1f && positionY < (petParams?.let { maxY(it.height) } ?: 0) -> "fall"
            touching || !freeMovement -> "idle"
            else -> mode
        }
        packPlayer?.select(action)
    }

    private fun savePosition() { PetAppearanceStore.savePosition(this, positionX.toInt(), positionY.toInt()) }
    private fun displaySize(): Pair<Int, Int> {
        if (Build.VERSION.SDK_INT >= 30) {
            val metrics = windowManager.maximumWindowMetrics
            val navigation = metrics.windowInsets.getInsetsIgnoringVisibility(WindowInsets.Type.navigationBars())
            displayLeft = navigation.left
            return (metrics.bounds.width() - navigation.right).coerceAtLeast(displayLeft) to
                (metrics.bounds.height() - navigation.bottom).coerceAtLeast(0)
        }
        @Suppress("DEPRECATION")
        val metrics = DisplayMetrics().also { windowManager.defaultDisplay.getRealMetrics(it) }
        val navigationId = resources.getIdentifier("navigation_bar_height", "dimen", "android")
        val navigation = if (navigationId > 0) resources.getDimensionPixelSize(navigationId) else 0
        displayLeft = 0
        val usable = DisplayMetrics().also { @Suppress("DEPRECATION") windowManager.defaultDisplay.getMetrics(it) }
        // Legacy displays expose no typed insets. A side navigation bar shrinks width instead.
        val sideNavigation = (metrics.widthPixels - usable.widthPixels).coerceAtLeast(0)
        return (metrics.widthPixels - sideNavigation).coerceAtLeast(0) to
            (metrics.heightPixels - if (sideNavigation > 0) 0 else navigation).coerceAtLeast(0)
    }
    private fun maxX(width: Int): Int = (displayArea.first - width).coerceAtLeast(displayLeft)
    private fun maxY(height: Int): Int = (displayArea.second - height).coerceAtLeast(0)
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
        if (::choreographer.isInitialized) choreographer.removeFrameCallback(frame)
        framePosted = false
        if (receiverRegistered) {
            try { unregisterReceiver(screenReceiver) } catch (_: IllegalArgumentException) {}
            receiverRegistered = false
        }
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
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    override fun onDestroy() { cleanup(); super.onDestroy() }
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        removeMenu()
        updateBounds()
        copyMotion()
        updatePosition()
        pacer.reset()
        syncFrames()
    }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val NOTIFICATION_CHANNEL = "floating_pet"
        private const val NOTIFICATION_ID = 1729
        private const val ACTION_STOP = "com.longu.ll.STOP_FLOATING_PET"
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
