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
import android.graphics.drawable.GradientDrawable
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
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/** A small, local movement engine. No scripts or external character code are executed. */
class FloatingPetService : Service() {
    private lateinit var windowManager: WindowManager
    private val handler = Handler(Looper.getMainLooper())
    private var petWindow: FrameLayout? = null
    private var petView: Pet3DView? = null
    private var meshFailed = false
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
    private var spriteFacing = 1f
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
    private var activeAnimations: Map<String, List<PetPackStore.Frame>> = emptyMap()
    private var builtinGait = false
    private var hasBuiltinWallClimb = false
    private var taskAction = ""
    private var taskActionUntil = 0L
    private var interactionPulseAt = -1L
    private var interactionScale = 1f
    private var taskStatus: String? = null
    private val taskReaction = PetTaskReaction()
    private val clearTaskStatus = Runnable { onTaskStatus(null) }
    private var baseTransform = PetSpriteTransform.of(0, 0, 1f, 0f)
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
            if (canWakeResting()) {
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
        val moving = canMove() && !motion.resting
        if (!destroyed && (moving || taskReaction.animating || interactionPulseAt >= 0L)) {
            pacer.configure(frameRate, displayHz())
            pacer.frame(time)?.let { dt ->
                val now = SystemClock.uptimeMillis()
                if (moving) {
                    motion.advance(dt)
                    copyMotion()
                }
                val changed = updateSpritePose(now)
                if (moving) {
                    updateAnimation(now)
                    renderMotion()
                } else if (changed) renderSprite()
            }
        }
        scheduleFrames()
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
        val view = Pet3DView(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
        }
        // Keep the real status ring and touch target still while the artwork reacts inside it.
        val window = FrameLayout(this).apply {
            addView(view, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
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
        installTouchHandler(window, params)
        windowManager.addView(window, params)
        petWindow = window
        petView = view
        petParams = params
        refreshLearning()
        renderTaskStatus(if (taskRunning) "running" else null)
        updateBounds()
        motion.place((positionX - displayLeft) / density(), positionY / density())
    }

    private fun applyImage(view: Pet3DView, state: Map<String, Any?>) {
        val imported = PetPackStore.active(this)
        val useMesh = imported == null && state["usingDefaultImage"] == true && state["builtin3d"] == true
        if (!useMesh) meshFailed = false
        if (useMesh && !meshFailed) {
            if (!view.showing3D) {
                // No dormant 2D timer, decode or cache while the mesh owns this ImageView.
                packPlayer?.close()
                packPlayer = null
                imageInitialized = false
                imageToken = null
                imageBytes = null
                activeAnimations = emptyMap()
                builtinGait = true
                hasBuiltinWallClimb = true
                spriteFacing = 1f
                view.scaleType = ImageView.ScaleType.FIT_CENTER
                view.setImageDrawable(null)
                view.pause3D(destroyed || !screenOn)
                view.start3D(smoothTurns = true) {
                    // Latch the fallback until the user switches mode/character. Never loop on failure.
                    meshFailed = true
                    if (!destroyed && petView === view) refreshAppearance()
                }
            }
            return
        }
        if (view.showing3D || !imageInitialized) {
            view.stop3D()
            view.setImageDrawable(null)
        }
        val player = packPlayer ?: PetPackPlayer(view).also { packPlayer = it }
        // Initialize pause before load: a service created while screen-off must not start decoding.
        player.setPaused(destroyed || !screenOn)
        player.setFacing(spriteFacing)
        val pack = imported ?: if (state["usingDefaultImage"] == true) {
            try { BuiltinPetStore.pack(this) } catch (_: Exception) { null }
        } else null
        val bytes = if (pack == null) state["imageBytes"] as? ByteArray else null
        val changed = !imageInitialized || pack?.token != imageToken ||
            (pack == null && !(bytes?.contentEquals(imageBytes) ?: (imageBytes == null)))
        activeAnimations = pack?.animations.orEmpty()
        builtinGait = imported == null && activeAnimations["walk"].orEmpty().size > 1
        hasBuiltinWallClimb = imported == null && activeAnimations.containsKey("wallclimb")
        if (changed) {
            if (view.drawable == null && pack != null) {
                // A visible baseline while the first asynchronous frame is loading.
                try {
                    if (imported == null) {
                        pack.animations.getValue("idle").first().file.let {
                            view.setImageBitmap(BitmapFactory.decodeFile(it.absolutePath))
                        }
                    } else {
                        assets.open("flutter_assets/assets/pets/dafeiyu/front.png").use {
                            view.setImageBitmap(BitmapFactory.decodeStream(it))
                        }
                    }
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

    private fun installTouchHandler(view: View, params: WindowManager.LayoutParams) {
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
                    if (petView?.showing3D == true || (hasBuiltinWallClimb && mode == "climb")) {
                        updateAnimation(SystemClock.uptimeMillis())
                    }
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

    // Let any walk, fall or wall attachment finish normally; hold only a natural ground rest.
    private fun canWakeResting() = canMove() && motion.resting && taskStatus != "running" && !taskReaction.animating

    private fun canReactToTask(now: Long) = canMove() && motion.resting &&
        pendingTap == null && now >= interactionUntil

    private fun syncFrames() {
        // Sprite playback is independent of movement, touch, menus and the free-movement setting.
        packPlayer?.setPaused(destroyed || !screenOn)
        petView?.pause3D(destroyed || !screenOn)
        if (destroyed) return
        if (updateSpritePose(SystemClock.uptimeMillis())) renderSprite()
        scheduleFrames()
    }

    private fun scheduleFrames() {
        if (destroyed) return
        val moving = canMove() && !motion.resting
        if (!moving) motion.pause()
        if (canWakeResting()) {
            if (idleSince == 0L) idleSince = SystemClock.uptimeMillis()
        } else idleSince = 0L
        val active = screenOn && petWindow != null && (moving || taskReaction.animating || interactionPulseAt >= 0L)
        if (!active) {
            if (framePosted) choreographer.removeFrameCallback(frame)
            framePosted = false
            pacer.reset()
        } else if (!framePosted) {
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
        petParams?.let {
            val scale = density()
            motion.setBounds((maxX(it.width) - displayLeft) / scale, maxY(it.height) / scale, it.width / scale)
        }
    }

    private fun copyMotion() {
        positionX = displayLeft + motion.x * density()
        positionY = motion.y * density()
        velocityY = motion.vy * density()
        facing = motion.facing
        mode = motion.mode
    }

    private fun renderMotion() {
        renderSprite()
        updatePosition()
    }

    private fun renderSprite() {
        petView?.let { view ->
            petParams?.let { applyTransform(view, it.width, it.height) }
        }
    }

    private fun applyTransform(view: ImageView, width: Int, height: Int) {
        // Only size or facing changes allocate a base transform, not animation frames.
        if (baseTransform.pivotX != width / 2f || baseTransform.pivotY != height.toFloat() || baseTransform.scaleX != spriteFacing) {
            baseTransform = PetSpriteTransform.of(width, height, spriteFacing, 0f)
        }
        val scaleX = baseTransform.scaleX * interactionScale
        val scaleY = (1f - motion.squash) * interactionScale * taskReaction.scaleY
        val lift = -height * taskReaction.lift
        // Setting pivotY alone locks Android's default pivotX at zero before first layout.
        // A left turn would then reflect every pixel outside this separately clipped window.
        // Avoid rewriting unchanged render properties on every Choreographer tick.
        if (view.pivotX != baseTransform.pivotX) view.pivotX = baseTransform.pivotX
        if (view.pivotY != baseTransform.pivotY) view.pivotY = baseTransform.pivotY
        if (view.scaleX != scaleX) view.scaleX = scaleX
        if (view.scaleY != scaleY) view.scaleY = scaleY
        if (view.translationY != lift) view.translationY = lift
    }

    private fun updateSpritePose(now: Long): Boolean {
        val taskChanged = taskReaction.update(now, taskStatus == "running", canReactToTask(now))
        val elapsed = now - interactionPulseAt
        val nextScale = when {
            interactionPulseAt < 0L -> 1f
            !screenOn || touching || menuView != null || elapsed >= 230L -> {
                interactionPulseAt = -1L
                1f
            }
            elapsed < 90L -> 1f - 0.14f * (elapsed / 90f)
            else -> 0.86f + 0.14f * ((elapsed - 90L) / 140f)
        }
        val changed = taskChanged || interactionScale != nextScale
        interactionScale = nextScale
        return changed
    }

    private fun updatePosition() {
        val view = petWindow ?: return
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
        val window = petWindow ?: return
        val state = PetAppearanceStore.state(this, true)
        interactionPulseAt = -1L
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
            try { windowManager.updateViewLayout(window, it) } catch (_: RuntimeException) { stopSafely() }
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
        refreshLearning()
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        if (petView == null) return
        val now = SystemClock.uptimeMillis()
        taskAction = ""
        taskActionUntil = 0L
        interactionAction = action
        interactionUntil = now + richDuration(action, 1600L)
        if (action == "play" && freeMovement) {
            motion.play()
            copyMotion()
        }
        updateAnimation(now, restart = true)
        // Existing tap/feed pulse rendered alongside squash rather than competing for scale.
        interactionPulseAt = if (!canMove() || motion.resting) now else -1L
        syncFrames()
    }

    private fun refreshLearning() {
        motion.setPlayAffinity(PetAppearanceStore.learning(this).playAffinity)
    }

    private fun onTaskStatus(status: String?) {
        if (destroyed || taskStatus == status) return
        handler.removeCallbacks(clearTaskStatus)
        val visibleStatus = if (screenOn || status == "running") status else null
        renderTaskStatus(visibleStatus)
        if (visibleStatus != null && visibleStatus != "running") {
            handler.postDelayed(clearTaskStatus, 2400L)
        }
        val now = SystemClock.uptimeMillis()
        taskReaction.onStatus(visibleStatus, now, canReactToTask(now))
        if (visibleStatus == "succeeded" && canReactToTask(now)) {
            val celebrateDuration = richDuration("celebrate", 0L)
            if (celebrateDuration > 0L) {
                taskAction = "celebrate"
                taskActionUntil = now + celebrateDuration
            }
        } else if (visibleStatus != "succeeded") {
            taskAction = ""
            taskActionUntil = 0L
        }
        updateAnimation(now)
        syncFrames()
    }

    private fun renderTaskStatus(status: String?) {
        val view = petWindow ?: return
        taskStatus = status
        val (label, color) = when (status) {
            "running" -> "任务进行中" to 0xFF3F6BE0.toInt()
            "succeeded" -> "任务成功" to 0xFF228262.toInt()
            "failed" -> "任务失败" to 0xFFB85040.toInt()
            "cancelled" -> "任务已取消" to 0xFF666E82.toInt()
            "unknown" -> "任务结果未知" to 0xFF975917.toInt()
            else -> "" to Color.TRANSPARENT
        }
        // Keep the ring in the foreground: assigning it as the background
        // would change the outline and clip the existing sprite.
        view.foreground = if (status == null) null else GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.TRANSPARENT)
            setStroke(dp(2), color)
        }
        view.contentDescription = if (label.isEmpty()) "龙骨宠物：单击摸摸，双击玩耍"
            else "龙骨宠物：$label，单击摸摸，双击玩耍"
    }

    private fun updateAnimation(now: Long, restart: Boolean = false) {
        if (draggingPet || touching || !freeMovement) {
            taskAction = ""
            taskActionUntil = 0L
        }
        val attachmentAction = if (!touching && freeMovement) {
            PetSpriteTransform.attachmentAction(mode, hasBuiltinWallClimb, motion.ascendingWall,
                motion.pullingUpWall && menuView == null)
        } else null
        val action = when {
            draggingPet -> "drag"
            now < interactionUntil -> interactionAction
            attachmentAction != null -> attachmentAction
            mode != "fly" && velocityY > 1f && positionY < (petParams?.let { maxY(it.height) } ?: 0) -> "fall"
            touching || !freeMovement -> "idle"
            now < taskActionUntil && taskAction.isNotEmpty() -> taskAction
            taskStatus == "running" && canMove() && motion.resting && pendingTap == null &&
                now >= interactionUntil && now >= taskActionUntil -> "working"
            builtinGait && motion.walkingStride -> "walk"
            else -> mode
        }
        val gait = PetSpriteTransform.gaitForAction(action, builtinGait, motion)
        val meshView = petView
        if (meshView != null && meshView.showing3D) {
            // The 3D camera owns left/right orientation; never mirror its pixels a second time.
            meshView.pose3D(action, PetSpriteTransform.meshYaw(action, motion), gait, restart)
            return
        }
        val nextFacing = PetSpriteTransform.facingForAction(facing, action)
        if (nextFacing != spriteFacing) {
            spriteFacing = nextFacing
            packPlayer?.setFacing(spriteFacing)
            renderSprite()
        }
        packPlayer?.select(action, now, gait)
    }

    private fun richDuration(action: String, fallback: Long): Long {
        if (petView?.showing3D == true) return if (action == "celebrate") 1200L else 1500L
        val frames = activeAnimations[action] ?: return fallback
        if (frames.size < 2) return fallback
        val total = frames.sumOf { it.durationMs.toLong() }
        return total.coerceIn(fallback, 6000L)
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
        petView?.stop3D()
        packPlayer?.close()
        packPlayer = null
        if (petParams != null) savePosition()
        removeMenu()
        petWindow?.let { try { windowManager.removeViewImmediate(it) } catch (_: RuntimeException) {} }
        petWindow = null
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
        private var taskRunning = false
        val isRunning: Boolean get() = running && instance?.overlayAllowed() == true

        fun refreshAppearanceIfRunning() { instance?.refreshAppearance() }
        fun refreshLearningIfRunning() { instance?.refreshLearning() }
        fun showTaskStatus(status: String?) {
            taskRunning = status == "running"
            instance?.onTaskStatus(status)
        }
        // Channel interactions have already persisted the counter/message before this visual feedback.
        fun showInteraction(action: String) {
            instance?.let { service ->
                val state = PetAppearanceStore.state(service, isRunning)
                service.animateInteraction(action, state["message"] as? String ?: "")
            }
        }
    }
}
