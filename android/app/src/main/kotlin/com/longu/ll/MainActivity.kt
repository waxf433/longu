package com.longu.ll

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.longu.ll/pet"
    private var petChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        rememberPetAction(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        rememberPetAction(intent)
        if (hasPendingPetAction()) petChannel?.invokeMethod("openChat", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        petChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        petChannel!!
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startFloatingPet" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName")
                            )
                            try {
                                startActivity(intent)
                                result.success(false)
                            } catch (error: RuntimeException) {
                                result.error("overlay_denied", error.message, null)
                            }
                        } else {
                            try {
                                if (FloatingPetService.isRunning) {
                                    result.success(true)
                                } else {
                                    startService(Intent(this, FloatingPetService::class.java))
                                    Handler(Looper.getMainLooper()).postDelayed({
                                        if (FloatingPetService.isRunning) result.success(true)
                                        else result.error("start_failed", "Pet overlay could not be displayed", null)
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
                    "savePetAppearance" -> {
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
                            PetAppearanceStore.saveAppearance(this, imageBytes, resetImage, size, fit, longPressMenu, freeMovement)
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

    companion object {
        @Volatile private var pendingPetAction: String? = null

        fun requestChat() {
            synchronized(MainActivity::class.java) { pendingPetAction = "chat" }
        }

        fun hasPendingPetAction(): Boolean = synchronized(MainActivity::class.java) { pendingPetAction != null }
    }
}
