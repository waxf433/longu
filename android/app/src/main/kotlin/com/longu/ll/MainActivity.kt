package com.longu.ll

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.InputStream
import java.util.concurrent.Executors
import java.util.concurrent.Future

class MainActivity : FlutterActivity() {
    private val channelName = "com.longu.ll/pet"
    private var petChannel: MethodChannel? = null
    private var voiceBridge: VoiceBridge? = null
    private var runtimeChannel: MethodChannel? = null
    private var harnessChannel: MethodChannel? = null
    private var rootBridge: RootBridge? = null
    private var linuxBridge: LinuxBridge? = null
    private var suiBridge: SuiBridge? = null
    private val createdAtMs = SystemClock.elapsedRealtime()
    private val packExecutor = Executors.newSingleThreadExecutor()
    private val packHandler = Handler(Looper.getMainLooper())
    private var pendingPackResult: MethodChannel.Result? = null
    private var packFuture: Future<*>? = null
    @Volatile private var packInput: InputStream? = null
    @Volatile private var activityDestroyed = false

    override fun onCreate(savedInstanceState: Bundle?) {
        rememberPetAction(intent)
        super.onCreate(savedInstanceState)
        // Ask Android for the smoothest mode available to the app. This is a
        // hint, not a forced refresh rate: devices without 120 Hz keep their
        // native mode and the Flutter ticker still follows display vsync.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.attributes = window.attributes.apply {
                preferredRefreshRate = 120f
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        rememberPetAction(intent)
        if (hasPendingPetAction()) petChannel?.invokeMethod("openChat", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        voiceBridge?.destroy()
        voiceBridge = VoiceBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        rootBridge?.destroy()
        rootBridge = RootBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        linuxBridge?.destroy()
        FloatingPetService.showTaskStatus(null)
        linuxBridge = LinuxBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        suiBridge?.destroy()
        suiBridge = SuiBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        runtimeChannel?.setMethodCallHandler(null)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry.registerViewFactory(
            Pet3DViewFactory.TYPE, Pet3DViewFactory(messenger)
        )
        harnessChannel?.setMethodCallHandler(null)
        harnessChannel = MethodChannel(messenger, "com.longu.ll/harness").apply {
            setMethodCallHandler { call, result ->
                val destination = HarnessDestinations.resolve(call.method, call.arguments as? String)
                if (destination == null) {
                    result.error("invalid_destination", "不支持的主机地址或页面", null)
                    return@setMethodCallHandler
                }
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(destination))
                if (call.method in setOf("plugins", "engine", "remote")) {
                    intent.setPackage(HarnessDestinations.GO_PACKAGE)
                } else {
                    intent.addCategory(Intent.CATEGORY_BROWSABLE)
                }
                try {
                    startActivity(intent)
                    result.success(null)
                } catch (_: RuntimeException) {
                    result.error("unavailable", "无法打开外部应用", null)
                }
            }
        }
        // Reading process PSS can be slow; never block the overlay's UI thread.
        runtimeChannel = MethodChannel(
            messenger, "com.longu.ll/runtime", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        )
        runtimeChannel!!.setMethodCallHandler { call, result ->
            if (call.method != "getRuntimeStatus") {
                result.notImplemented()
            } else {
                try {
                    val memory = Debug.MemoryInfo()
                    Debug.getMemoryInfo(memory)
                    val now = SystemClock.elapsedRealtime()
                    val startedAt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        Process.getStartElapsedRealtime()
                    } else createdAtMs
                    result.success(mapOf(
                        "pssKb" to memory.totalPss,
                        "cpuTimeMs" to Process.getElapsedCpuTime(),
                        "elapsedMs" to now,
                        "processors" to Runtime.getRuntime().availableProcessors(),
                        "uptimeMs" to (now - startedAt)
                    ))
                } catch (_: RuntimeException) {
                    result.error("runtime_unavailable", "暂时无法读取龙骨运行状态", null)
                }
            }
        }
        petChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        petChannel!!
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canDrawOverlays" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)
                    )
                    "openOverlayPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                            result.success(null)
                        } else {
                            try {
                                startActivity(Intent(
                                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:$packageName")
                                ))
                                result.success(null)
                            } catch (_: RuntimeException) {
                                result.error("settings_unavailable", "无法打开悬浮窗授权页，请在系统应用设置中开启", null)
                            }
                        }
                    }
                    "startFloatingPet" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
                            // Permission changes are initiated only by the settings page.
                            result.success(false)
                        } else {
                            try {
                                if (FloatingPetService.isRunning) {
                                    PetAppearanceStore.setManuallyClosed(this, false)
                                    result.success(true)
                                } else {
                                    PetAppearanceStore.setManuallyClosed(this, false)
                                    val service = Intent(this, FloatingPetService::class.java)
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(service)
                                    else startService(service)
                                    Handler(Looper.getMainLooper()).postDelayed({
                                        if (FloatingPetService.isRunning) {
                                            PetAppearanceStore.setManuallyClosed(this, false)
                                            result.success(true)
                                        } else result.error("start_failed", "Pet overlay could not be displayed", null)
                                    }, 120L)
                                }
                            } catch (error: SecurityException) {
                                result.error("overlay_denied", error.message, null)
                            } catch (error: RuntimeException) {
                                result.error("start_failed", error.message, null)
                            }
                        }
                    }
                    "stopFloatingPet" -> {
                        try {
                            PetAppearanceStore.setManuallyClosed(this, true)
                            stopService(Intent(this, FloatingPetService::class.java))
                            result.success(null)
                        } catch (error: RuntimeException) {
                            result.error("stop_failed", error.message, null)
                        }
                    }
                    "getPetState" -> {
                        try {
                            result.success(PetAppearanceStore.state(this, FloatingPetService.isRunning))
                        } catch (error: RuntimeException) {
                            result.error("state_failed", error.message, null)
                        }
                    }
                    "setPet3D" -> {
                        val enabled = (call.arguments as? Map<*, *>)?.get("enabled") as? Boolean
                        if (enabled == null) {
                            result.error("invalid_pet_3d", "enabled must be a boolean", null)
                        } else if (pendingPackResult != null) {
                            result.error("pack_busy", "Finish the pet pack operation first", null)
                        } else {
                            pendingPackResult = result
                            runPackOperation(refresh = true) {
                                PetAppearanceStore.setBuiltin3D(applicationContext, enabled)
                                PetAppearanceStore.state(applicationContext, FloatingPetService.isRunning)
                            }
                        }
                    }
                    "pickPetPack" -> {
                        if (pendingPackResult != null) {
                            result.error("pack_busy", "Another pet pack operation is running", null)
                        } else {
                            pendingPackResult = result
                            try {
                                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "application/zip"
                                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/zip", "application/x-zip-compressed", "application/octet-stream"))
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }, PICK_PET_PACK)
                            } catch (error: Exception) {
                                pendingPackResult = null
                                result.error("pack_picker_failed", error.message, null)
                            }
                        }
                    }
                    "getPetPackPreview" -> {
                        val args = call.arguments as? Map<*, *>
                        val token = args?.get("token") as? String
                        val action = args?.get("action") as? String
                        val facingLeft = args?.get("facingLeft") as? Boolean
                        if (pendingPackResult != null) {
                            result.error("pack_busy", "Another pet pack operation is running", null)
                        } else if (token == null || action == null || facingLeft == null) {
                            result.error("invalid_pack", "token, action and facingLeft are required", null)
                        } else {
                            pendingPackResult = result
                            runPackOperation(refresh = false) {
                                PetPackStore.preview(token, action, facingLeft)
                            }
                        }
                    }
                    "getPetPackLibrary" -> {
                        if (pendingPackResult != null) result.error("pack_busy", "Another pet pack operation is running", null)
                        else {
                            pendingPackResult = result
                            runPackOperation(refresh = false) { PetPackStore.library(applicationContext) }
                        }
                    }
                    "confirmPetPack", "cancelPetPack", "removePetPack", "activatePetPack", "deletePetPack" -> {
                        val token = (call.arguments as? Map<*, *>)?.get("token") as? String
                        if (pendingPackResult != null) {
                            result.error("pack_busy", "Another pet pack operation is running", null)
                        } else if (call.method != "removePetPack" && token == null) {
                            result.error("invalid_pack", "token is required", null)
                        } else {
                            pendingPackResult = result
                            runPackOperation(refresh = call.method != "cancelPetPack") {
                                when (call.method) {
                                    "confirmPetPack" -> {
                                        val previousState = PetAppearanceStore.state(applicationContext, FloatingPetService.isRunning)
                                        PetPackStore.confirm(applicationContext, token!!)
                                        committedPackState(previousState)
                                    }
                                    "removePetPack" -> {
                                        val previousState = PetAppearanceStore.state(applicationContext, FloatingPetService.isRunning)
                                        PetPackStore.deactivate(applicationContext)
                                        committedPackState(previousState)
                                    }
                                    "activatePetPack" -> {
                                        val previousState = PetAppearanceStore.state(applicationContext, FloatingPetService.isRunning)
                                        PetPackStore.activate(applicationContext, token!!)
                                        committedPackState(previousState)
                                    }
                                    "deletePetPack" -> {
                                        PetPackStore.delete(applicationContext, token!!)
                                        null
                                    }
                                    else -> { PetPackStore.cancel(applicationContext, token!!); null }
                                }
                            }
                        }
                    }
                    "savePetAppearance" -> {
                        if (pendingPackResult != null) {
                            result.error("pack_busy", "Finish the pet pack operation first", null)
                            return@setMethodCallHandler
                        }
                        val appearanceArgs = call.arguments as? Map<*, *>
                        if (appearanceArgs?.get("imageBytes") != null || appearanceArgs?.get("resetImage") == true) {
                            pendingPackResult = result
                            runPackOperation(refresh = true) {
                                val args = appearanceArgs!!
                                require(args["imageBytes"] == null || args["imageBytes"] is ByteArray) { "imageBytes must be bytes" }
                                val previous = PetAppearanceStore.state(applicationContext, FloatingPetService.isRunning)
                                val rawRate = args["frameRate"]
                                require(rawRate == null || (rawRate is Number && rawRate.toDouble().isFinite() && rawRate.toDouble() % 1.0 == 0.0))
                                PetAppearanceStore.saveAppearance(applicationContext, args["imageBytes"] as? ByteArray,
                                    args["resetImage"] as? Boolean ?: false, (args["size"] as? Number)?.toInt() ?: 80,
                                    args["fit"] as? String ?: "contain", args["longPressMenu"] as? Boolean ?: (previous["longPressMenu"] as? Boolean ?: false),
                                    args["freeMovement"] as? Boolean ?: (previous["freeMovement"] as? Boolean ?: true),
                                    if (rawRate is Number) rawRate.toDouble().coerceIn(15.0, 120.0).toInt() else previous["frameRate"] as? Int ?: 60)
                                committedPackState(previous)
                            }
                            return@setMethodCallHandler
                        }
                        try {
                            val args = call.arguments as? Map<*, *> ?: emptyMap<Any?, Any?>()
                            if (args["imageBytes"] != null && args["imageBytes"] !is ByteArray) {
                                throw IllegalArgumentException("imageBytes must be bytes")
                            }
                            val imageBytes = args["imageBytes"] as? ByteArray
                            val resetImage = args["resetImage"] as? Boolean ?: false
                            val size = (args["size"] as? Number)?.toInt() ?: 80
                            val fit = args["fit"] as? String ?: "contain"
                            val state = PetAppearanceStore.state(this, FloatingPetService.isRunning)
                            val longPressMenu = args["longPressMenu"] as? Boolean ?: (state["longPressMenu"] as? Boolean ?: false)
                            val freeMovement = args["freeMovement"] as? Boolean ?: (state["freeMovement"] as? Boolean ?: true)
                            val rawFrameRate = args["frameRate"]
                            require(rawFrameRate == null || (rawFrameRate is Number &&
                                rawFrameRate.toDouble().isFinite() && rawFrameRate.toDouble() % 1.0 == 0.0)) {
                                "frameRate must be an integer"
                            }
                            val frameRate = if (rawFrameRate is Number) rawFrameRate.toDouble().coerceIn(15.0, 120.0).toInt()
                                else state["frameRate"] as? Int ?: 60
                            PetAppearanceStore.saveAppearance(this, imageBytes, resetImage, size, fit, longPressMenu, freeMovement, frameRate)
                            FloatingPetService.refreshAppearanceIfRunning()
                            result.success(PetAppearanceStore.state(this, FloatingPetService.isRunning))
                        } catch (error: IllegalArgumentException) {
                            result.error("invalid_image", error.message, null)
                        } catch (error: Exception) {
                            result.error("save_failed", error.message, null)
                        }
                    }
                    "interactWithPet" -> {
                        try {
                            val action = (call.arguments as? Map<*, *>)?.get("action") as? String
                            if (action != "pet" && action != "feed" && action != "play") throw IllegalArgumentException("Unknown pet action")
                            val state = PetAppearanceStore.interact(this, action)
                            FloatingPetService.showInteraction(action)
                            result.success(state)
                        } catch (error: IllegalArgumentException) {
                            result.error("invalid_action", error.message, null)
                        } catch (error: RuntimeException) {
                            result.error("interaction_failed", error.message, null)
                        }
                    }
                    "showPetTaskStatus" -> {
                        val status = call.arguments as? String
                        if (status !in setOf("running", "succeeded", "failed", "cancelled", "unknown")) {
                            result.error("invalid_task_status", "Unknown task status", null)
                        } else {
                            FloatingPetService.showTaskStatus(status)
                            result.success(null)
                        }
                    }
                    "petLearningState", "setPetLearningEnabled", "resetPetLearning" -> {
                        val enabled = call.arguments as? Boolean
                        if (call.method == "setPetLearningEnabled" && enabled == null) {
                            result.error("invalid_learning_setting", "Expected a boolean", null)
                        } else {
                            try {
                                val state = when (call.method) {
                                    "setPetLearningEnabled" -> PetAppearanceStore.setLearningEnabled(this, enabled!!)
                                    "resetPetLearning" -> PetAppearanceStore.resetLearning(this)
                                    else -> PetAppearanceStore.learningState(this)
                                }
                                result.success(state)
                            } catch (_: RuntimeException) {
                                result.error("learning_unavailable", "Pet learning is unavailable", null)
                            } finally {
                                if (call.method != "petLearningState") FloatingPetService.refreshLearningIfRunning()
                            }
                        }
                    }
                    "consumePendingPetAction" -> {
                        val action = synchronized(MainActivity::class.java) {
                            val pending = pendingPetAction
                            pendingPetAction = null
                            pending
                        }
                        result.success(action)
                    }
                    else -> result.notImplemented()
                }
            }
        if (hasPendingPetAction()) {
            // The pending marker is deliberately retained until Flutter consumes it.
            petChannel?.invokeMethod("openChat", null)
        }
    }

    private fun rememberPetAction(intent: Intent?) {
        if (intent?.getBooleanExtra("openChat", false) == true) {
            synchronized(MainActivity::class.java) { pendingPetAction = "chat" }
            intent.removeExtra("openChat")
        }
    }

    @Deprecated("Uses the platform document picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (voiceBridge?.onActivityResult(requestCode, resultCode, data) == true) return
        if (requestCode != PICK_PET_PACK || pendingPackResult == null) return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            pendingPackResult?.success(null)
            pendingPackResult = null
            return
        }
        runPackOperation(refresh = false) {
            val input = contentResolver.openInputStream(uri) ?: throw IllegalArgumentException("Could not read selected ZIP")
            packInput = input
            try {
                val preview = input.use { PetPackStore.stage(applicationContext, it) }
                if (activityDestroyed) {
                    PetPackStore.cancel(applicationContext, preview.getValue("token") as String)
                    null
                } else preview
            } finally { packInput = null }
        }
    }

    private fun runPackOperation(refresh: Boolean, operation: () -> Any?) {
        packFuture = packExecutor.submit {
            try {
                val value = operation()
                packHandler.post {
                    if (!activityDestroyed) {
                        if (refresh) try { FloatingPetService.refreshAppearanceIfRunning() } catch (_: RuntimeException) { }
                        val result = pendingPackResult
                        pendingPackResult = null
                        result?.success(value)
                    } else if (value is Map<*, *> && value["token"] is String) {
                        // A completed preview racing Activity destruction must not remain staged.
                        PetPackStore.cancel(applicationContext, value["token"] as String)
                    }
                }
            } catch (error: Exception) {
                packHandler.post {
                    if (!activityDestroyed) {
                        pendingPackResult?.error(if (error is PetPackLibrary.CapacityException) "library_full" else "invalid_pack",
                            error.message ?: "Pet pack operation failed", null)
                        pendingPackResult = null
                    }
                }
            }
        }
    }

    private fun committedPackState(previous: Map<String, Any?>): Map<String, Any?> = try {
        PetAppearanceStore.state(applicationContext, FloatingPetService.isRunning)
    } catch (_: Exception) {
        previous + mapOf("petPack" to PetPackStore.active(applicationContext)?.metadata(),
            "imageBytes" to PetPackStore.previewBytes(applicationContext))
    }

    override fun onStop() {
        // Stop reading in the background, but retain system recognition Activity results.
        voiceBridge?.stop()
        voiceBridge?.releaseCallOutput()
        super.onStop()
    }

    override fun onDestroy() {
        activityDestroyed = true
        voiceBridge?.destroy()
        voiceBridge = null
        rootBridge?.destroy()
        rootBridge = null
        linuxBridge?.destroy()
        FloatingPetService.showTaskStatus(null)
        linuxBridge = null
        suiBridge?.destroy()
        suiBridge = null
        pendingPackResult?.error("pack_cancelled", "Activity was destroyed", null)
        pendingPackResult = null
        packFuture?.cancel(true)
        try { packInput?.close() } catch (_: Exception) { }
        packExecutor.shutdownNow()
        petChannel?.setMethodCallHandler(null)
        petChannel = null
        runtimeChannel?.setMethodCallHandler(null)
        runtimeChannel = null
        harnessChannel?.setMethodCallHandler(null)
        harnessChannel = null
        super.onDestroy()
    }

    companion object {
        private const val PICK_PET_PACK = 8451
        @Volatile private var pendingPetAction: String? = null

        fun requestChat() {
            synchronized(MainActivity::class.java) { pendingPetAction = "chat" }
        }

        fun hasPendingPetAction(): Boolean = synchronized(MainActivity::class.java) { pendingPetAction != null }
    }
}
