package com.longu.ll

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executors

/**
 * Phase C minimal Root broker.
 *
 * Flutter can ask for non-root environment information or start the one fixed
 * read-only probe below. No command, path, shell argument or file is accepted
 * from Dart. The broker never retries; each invocation is a separate user
 * action confirmed in the Flutter UI first.
 */
class RootBridge(private val context: Context, messenger: BinaryMessenger) {
    private val methods = MethodChannel(messenger, "com.longu.ll/root")
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile private var probeRunning = false
    @Volatile private var destroyed = false
    @Volatile private var currentProcess: Process? = null

    init {
        methods.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getEnvironment" -> {
                try {
                    result.success(environment())
                } catch (_: Exception) {
                    result.error("environment_unavailable", "无法读取设备环境信息", null)
                }
            }
            "probeRootIdentity" -> {
                if (probeRunning) {
                    result.error("probe_busy", "已有 Root 检查正在进行", null)
                    return
                }
                probeRunning = true
                try {
                    executor.execute {
                        val value = try {
                            runProbe()
                        } catch (_: Exception) {
                            RootRules.unavailable("Root 检查执行失败，结果未知。请先查看 Root 管理器，再手动重试。")
                        }
                        mainHandler.post {
                            probeRunning = false
                            if (!destroyed) result.success(value)
                        }
                    }
                } catch (_: RuntimeException) {
                    probeRunning = false
                    result.error("probe_unavailable", "无法启动 Root 检查", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun environment(): Map<String, Any?> {
        val packageManager = context.packageManager
        val flags = PackageManager.PackageInfoFlags.of(0)
        val managers = RootRules.MANAGERS.map { manager ->
            var installed = false
            var version: String? = null
            try {
                val info = packageManager.getPackageInfo(manager.packageName, flags)
                installed = true
                version = info.versionName
            } catch (_: PackageManager.NameNotFoundException) {
                // Not installed, or hidden from this app by the system.
            }
            mapOf(
                "id" to manager.id,
                "name" to manager.name,
                "packageName" to manager.packageName,
                "installed" to installed,
                "version" to version,
            )
        }
        return mapOf(
            "androidRelease" to Build.VERSION.RELEASE,
            "sdkInt" to Build.VERSION.SDK_INT,
            "abis" to Build.SUPPORTED_ABIS.toList(),
            "kernel" to (System.getProperty("os.version") ?: ""),
            "appUid" to android.os.Process.myUid(),
            "managers" to managers,
            "probeCommand" to RootRules.PROBE_DISPLAY,
            "probeTimeoutMs" to RootRules.PROBE_TIMEOUT_MS,
        )
    }

    private fun runProbe(): Map<String, Any?> {
        val process = try {
            ProcessBuilder("su", "-c", RootRules.PROBE_COMMAND).start()
        } catch (_: IOException) {
            return RootRules.unavailable("未找到可用的 su。Root 管理器可能未安装、未启用或未向本应用开放。")
        } catch (_: SecurityException) {
            return RootRules.unavailable("系统拒绝启动 su。请检查 Root 管理器或设备安全策略。")
        }
        currentProcess = process
        try {
            try {
                process.outputStream.close()
            } catch (_: IOException) {
            }
            val stdout = StringBuilder()
            val stderr = StringBuilder()
            val outThread = Thread { readInto(process.inputStream, stdout) }.apply {
                isDaemon = true
                name = "dragonbone-root-stdout"
                start()
            }
            val errThread = Thread { readInto(process.errorStream, stderr) }.apply {
                isDaemon = true
                name = "dragonbone-root-stderr"
                start()
            }
            val deadline = SystemClock.elapsedRealtime() + RootRules.PROBE_TIMEOUT_MS
            var exitCode: Int? = null
            while (SystemClock.elapsedRealtime() < deadline) {
                try {
                    exitCode = process.exitValue()
                    break
                } catch (_: IllegalThreadStateException) {
                    try {
                        Thread.sleep(50)
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        break
                    }
                }
            }
            if (exitCode == null) {
                // The user may not have answered the manager prompt. Report an
                // unknown result and do not retry automatically.
                kill(process)
                outThread.join(200)
                errThread.join(200)
                return RootRules.classify(null, stdout.toString(), stderr.toString(), true)
            }
            outThread.join(500)
            errThread.join(500)
            return RootRules.classify(exitCode, stdout.toString(), stderr.toString(), false)
        } finally {
            currentProcess = null
            kill(process)
        }
    }

    private fun readInto(stream: InputStream, target: StringBuilder) {
        try {
            stream.bufferedReader().use { reader ->
                val buffer = CharArray(1024)
                while (true) {
                    val count = reader.read(buffer)
                    if (count < 0) break
                    synchronized(target) {
                        if (target.length < 8192) target.append(buffer, 0, count)
                    }
                }
            }
        } catch (_: IOException) {
        }
    }

    private fun kill(process: Process) {
        try {
            // Process.destroyForcibly() exists from API 26. Use it when the
            // runtime provides it and fall back to destroy() on older releases.
            process.javaClass.getMethod("destroyForcibly").invoke(process)
        } catch (_: Exception) {
            try {
                process.destroy()
            } catch (_: Exception) {
            }
        }
    }

    fun destroy() {
        destroyed = true
        probeRunning = false
        methods.setMethodCallHandler(null)
        currentProcess?.let { kill(it) }
        currentProcess = null
        executor.shutdownNow()
    }
}
