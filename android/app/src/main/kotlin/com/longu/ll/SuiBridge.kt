package com.longu.ll

import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import rikka.shizuku.Shizuku
import rikka.sui.Sui

/**
 * Sui/Shizuku authorization bridge.
 *
 * Sui and Shizuku share the Shizuku API and are a separate channel from Root.
 * This bridge only exposes service/permission status and the permission
 * request; it performs no privileged operation yet and never treats a Sui
 * grant as Root authorization. ShizukuProvider (manifest) initializes Sui
 * automatically, so Sui.init must not be called again here.
 */
class SuiBridge(private val context: Context, messenger: BinaryMessenger) {
    private val methods = MethodChannel(messenger, "com.longu.ll/sui")
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile private var destroyed = false

    private val permissionListener = Shizuku.OnRequestPermissionResultListener { requestCode, grantResult ->
        if (requestCode == REQUEST_CODE) {
            val granted = grantResult == PackageManager.PERMISSION_GRANTED
            emit(status(message = if (granted) "Sui/Shizuku 授权已允许。" else "Sui/Shizuku 授权被拒绝。"))
        }
    }
    private val binderReceived = Shizuku.OnBinderReceivedListener { emit(status()) }
    private val binderDead = Shizuku.OnBinderDeadListener { emit(status()) }

    init {
        methods.setMethodCallHandler(::handle)
        Shizuku.addBinderReceivedListener(binderReceived)
        Shizuku.addBinderDeadListener(binderDead)
        Shizuku.addRequestPermissionResultListener(permissionListener)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> result.success(status())
            "requestPermission" -> {
                val current = status()
                if (current["available"] != true || current["preV11"] == true || current["granted"] == true) {
                    result.success(current)
                    return
                }
                try {
                    Shizuku.requestPermission(REQUEST_CODE)
                    result.success(status(requested = true))
                } catch (error: Exception) {
                    result.error("request_failed", error.message ?: "无法发起 Sui/Shizuku 授权申请", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun status(
        requested: Boolean = false,
        message: String? = null,
    ): Map<String, Any?> {
        val available = try {
            Shizuku.pingBinder()
        } catch (_: Throwable) {
            false
        }
        if (!available) {
            return mapOf(
                "available" to false,
                "isSui" to false,
                "granted" to false,
                "requested" to requested,
                "uid" to null,
                "version" to null,
                "preV11" to false,
                "rationale" to false,
                "message" to (message ?: "未检测到 Sui/Shizuku 服务。请先安装并启动 Sui 或 Shizuku。"),
            )
        }
        val isSui = try {
            Sui.isSui()
        } catch (_: Throwable) {
            false
        }
        val preV11 = try {
            Shizuku.isPreV11()
        } catch (_: Throwable) {
            false
        }
        val granted = try {
            Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        } catch (_: Throwable) {
            false
        }
        val uid = try {
            Shizuku.getUid()
        } catch (_: Throwable) {
            -1
        }
        val version = try {
            Shizuku.getVersion()
        } catch (_: Throwable) {
            -1
        }
        val rationale = try {
            Shizuku.shouldShowRequestPermissionRationale()
        } catch (_: Throwable) {
            false
        }
        val resolvedMessage = message ?: when {
            preV11 -> "当前 Sui/Shizuku 服务版本过旧，不支持授权申请。"
            granted -> "Sui/Shizuku 已授权（服务端 UID ${if (uid >= 0) uid else "未知"}；仅表示该通道身份，不等于 Root 授权）。"
            requested -> "已发起 Sui/Shizuku 授权申请，请在弹窗中允许。"
            rationale -> "Sui/Shizuku 授权此前被拒绝；可重新点击申请，或先在 Sui/Shizuku 管理器中允许。"
            else -> "Sui/Shizuku 服务可用，尚未授权。"
        }
        return mapOf(
            "available" to true,
            "isSui" to isSui,
            "granted" to granted,
            "requested" to requested,
            "uid" to if (uid >= 0) uid else null,
            "version" to if (version >= 0) version else null,
            "preV11" to preV11,
            "rationale" to rationale,
            "message" to resolvedMessage,
        )
    }

    private fun emit(value: Map<String, Any?>) {
        mainHandler.post {
            if (!destroyed) methods.invokeMethod("suiStatus", value)
        }
    }

    fun destroy() {
        destroyed = true
        methods.setMethodCallHandler(null)
        try {
            Shizuku.removeRequestPermissionResultListener(permissionListener)
            Shizuku.removeBinderReceivedListener(binderReceived)
            Shizuku.removeBinderDeadListener(binderDead)
        } catch (_: Throwable) {
        }
    }

    companion object {
        private const val REQUEST_CODE = 4201
    }
}
