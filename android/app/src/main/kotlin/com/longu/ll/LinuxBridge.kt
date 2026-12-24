package com.longu.ll

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.system.Os
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Flutter bridge for the app-managed Linux environment.
 *
 * Rootfs download/verification/installation is app-private and needs no Root.
 * Starting a chroot and the minimal pseudo-filesystem mounts use the fixed
 * wrappers in ChrootRules; the user command itself always runs inside the
 * chroot as the app UID ("dragon"), never as Root. No Android user directory
 * is mounted in phase D.
 */
class LinuxBridge(private val context: Context, messenger: BinaryMessenger) {
    private val methods = MethodChannel(messenger, "com.longu.ll/linux")
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val taskExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile private var destroyed = false
    @Volatile private var taskRunning = false
    @Volatile private var currentTaskId: String? = null
    @Volatile private var currentProcess: Process? = null
    @Volatile private var currentTaskCommand: String? = null
    @Volatile private var currentTaskWorkdir: String? = null
    @Volatile private var cancelRequested = false
    @Volatile private var fixedRunning = false
    @Volatile private var fixedProcess: Process? = null

    init {
        methods.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getEnvironment" -> runIo(result) {
                environment()
            }
            "installRootfs" -> {
                if (taskRunning || fixedRunning) {
                    result.error("linux_busy", "已有 Linux 操作正在进行", null)
                    return
                }
                val args = call.arguments as? Map<*, *> ?: emptyMap<Any?, Any?>()
                val version = args["version"] as? String
                val sha256 = args["sha256"] as? String
                val sourceUrl = args["sourceUrl"] as? String ?: ""
                val fileName = args["fileName"] as? String
                if (version.isNullOrBlank() || sha256 == null || fileName.isNullOrBlank() ||
                    fileName.contains('/') || fileName.contains('\\') || fileName.contains("..")
                ) {
                    result.error("invalid_args", "缺少或无效的 rootfs 参数", null)
                    return
                }
                runIo(result) {
                    val archive = File(File(context.filesDir, "linux/downloads"), fileName)
                    RootfsInstaller.install(context.filesDir, archive, version, sha256, sourceUrl)
                    environment()
                }
            }
            "uninstallRootfs" -> {
                if (taskRunning || fixedRunning) {
                    result.error("linux_busy", "已有 Linux 操作正在进行", null)
                    return
                }
                val deleteProjects = (call.arguments as? Map<*, *>)?.get("deleteProjects") as? Boolean ?: false
                runIo(result) {
                    val removed = RootfsInstaller.uninstall(context.filesDir, deleteProjects)
                    mapOf(
                        "removed" to removed,
                        "environment" to environment(),
                    )
                }
            }
            "checkChrootSupport" -> {
                if (fixedRunning || taskRunning) {
                    result.error("support_busy", "已有 chroot 操作正在进行", null)
                    return
                }
                fixedRunning = true
                runIo(result, onFinally = { fixedRunning = false }) {
                    val raw = runFixedSu(ChrootRules.SUPPORT_COMMAND, ChrootRules.SUPPORT_TIMEOUT_MS)
                    if (raw.unavailable) {
                        ChrootRules.supportUnavailable("未找到可用的 su。Root 管理器可能未安装或未授权。")
                    } else {
                        ChrootRules.parseSupport(raw.exitCode, raw.stdout, raw.stderr, raw.timedOut)
                    }
                }
            }
            "cleanupChroot" -> {
                if (fixedRunning || taskRunning) {
                    result.error("support_busy", "已有 Linux 任务或 chroot 操作正在进行", null)
                    return
                }
                fixedRunning = true
                runIo(result, onFinally = { fixedRunning = false }) {
                    val rootfs = File(context.filesDir, "linux/rootfs")
                    val raw = runFixedSu(ChrootRules.cleanupWrapper(rootfs.absolutePath), 60_000L)
                    if (raw.unavailable) {
                        mapOf(
                            "status" to "unavailable",
                            "exitCode" to null,
                            "output" to "",
                            "message" to "未找到可用的 su，无法清理挂载。",
                        )
                    } else {
                        val status = when {
                            raw.timedOut -> "timeout"
                            raw.exitCode == 0 -> "done"
                            else -> "failed"
                        }
                        val output = ChrootRules.truncate(
                            ChrootRules.sanitize(listOf(raw.stdout, raw.stderr).filter { it.isNotBlank() }.joinToString("\n")),
                        )
                        mapOf(
                            "status" to status,
                            "exitCode" to raw.exitCode,
                            "output" to output,
                            "message" to when (status) {
                                "done" -> "已清理本项目 chroot 的挂载点。"
                                "timeout" -> "清理超时，结果未知；请稍后手动重试。"
                                else -> "清理命令失败，请查看输出。"
                            },
                        )
                    }
                }
            }
            "runChrootCommand" -> startTask(call, result)
            "cancelTask" -> {
                val id = (call.arguments as? Map<*, *>)?.get("taskId") as? String
                if (id == null || id != currentTaskId || !taskRunning) {
                    result.success(
                        mapOf("status" to "unknown", "message" to "没有匹配的运行中任务"),
                    )
                } else {
                    cancelRequested = true
                    currentProcess?.let { kill(it) }
                    result.success(
                        mapOf(
                            "status" to "cancel_requested",
                            "message" to "已发送取消请求；结果以任务事件为准，不会自动重试。",
                        ),
                    )
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun runIo(
        result: MethodChannel.Result,
        onFinally: () -> Unit = {},
        block: () -> Any?,
    ) {
        try {
            ioExecutor.execute {
                var value: Any? = null
                var error: Exception? = null
                try {
                    value = block()
                } catch (exception: Exception) {
                    error = exception
                } finally {
                    onFinally()
                }
                mainHandler.post {
                    if (destroyed) return@post
                    if (error != null) {
                        result.error(errorCode(error), error.message ?: "Linux 环境操作失败", null)
                    } else {
                        result.success(value)
                    }
                }
            }
        } catch (_: RuntimeException) {
            onFinally()
            result.error("linux_unavailable", "Linux 环境操作不可用", null)
        }
    }

    private fun errorCode(error: Exception): String = when {
        error.message?.contains("SHA-256") == true -> "checksum_mismatch"
        error.message?.contains("正在使用") == true -> "rootfs_busy"
        error.message?.contains("存储空间") == true -> "storage_insufficient"
        error.message?.contains("rootfs") == true || error.message?.contains("Ubuntu") == true -> "invalid_rootfs"
        error is IllegalArgumentException -> "invalid_args"
        else -> "linux_error"
    }

    private data class SuRun(
        val exitCode: Int?,
        val stdout: String,
        val stderr: String,
        val timedOut: Boolean,
        val unavailable: Boolean,
    )

    private fun runFixedSu(script: String, timeoutMs: Long): SuRun {
        val process = try {
            ProcessBuilder("su", "-c", script).start()
        } catch (_: IOException) {
            return SuRun(null, "", "", false, true)
        } catch (_: SecurityException) {
            return SuRun(null, "", "", false, true)
        }
        fixedProcess = process
        try {
            try {
                process.outputStream.close()
            } catch (_: IOException) {
            }
            val stdout = StringBuilder()
            val stderr = StringBuilder()
            val outThread = Thread { readInto(process.inputStream, stdout) }.apply {
                isDaemon = true
                start()
            }
            val errThread = Thread { readInto(process.errorStream, stderr) }.apply {
                isDaemon = true
                start()
            }
            val deadline = SystemClock.elapsedRealtime() + timeoutMs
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
                kill(process)
                outThread.join(200)
                errThread.join(200)
                return SuRun(null, stdout.toString(), stderr.toString(), true, false)
            }
            outThread.join(500)
            errThread.join(500)
            return SuRun(exitCode, stdout.toString(), stderr.toString(), false, false)
        } finally {
            fixedProcess = null
            kill(process)
        }
    }

    private fun startTask(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<Any?, Any?>()
        val command = args["command"] as? String
        val workdir = args["workingDirectory"] as? String
        if (command.isNullOrBlank() || workdir == null) {
            result.error("invalid_args", "缺少命令或工作目录", null)
            return
        }
        if (taskRunning || fixedRunning) {
            result.error("task_busy", "已有 Linux 任务或 chroot 操作正在进行", null)
            return
        }
        val linux = File(context.filesDir, "linux")
        val rootfs = File(linux, "rootfs")
        if (!File(rootfs, "bin/bash").isFile) {
            result.error("rootfs_missing", "尚未安装 Linux 环境", null)
            return
        }
        File(linux, "projects").mkdirs()
        val script = try {
            ChrootRules.buildWrapper(
                rootfs.absolutePath,
                File(linux, "projects").absolutePath,
                command,
                workdir,
                android.os.Process.myUid(),
                Os.getgid(),
            )
        } catch (error: IllegalArgumentException) {
            result.error("invalid_command", error.message ?: "参数无效", null)
            return
        }
        val id = UUID.randomUUID().toString()
        taskRunning = true
        currentTaskId = id
        currentTaskCommand = command
        currentTaskWorkdir = ChrootRules.normalizeRelativeWorkdir(workdir)
        cancelRequested = false
        try {
            taskExecutor.execute {
                val process = try {
                    ProcessBuilder("su", "-c", script).start()
                } catch (_: IOException) {
                    mainHandler.post {
                        if (currentTaskId == id) resetTask()
                        if (!destroyed) result.error("su_unavailable", "未找到可用的 su，无法启动 chroot。", null)
                    }
                    return@execute
                } catch (_: SecurityException) {
                    mainHandler.post {
                        if (currentTaskId == id) resetTask()
                        if (!destroyed) result.error("su_denied", "系统拒绝启动 su，无法启动 chroot。", null)
                    }
                    return@execute
                }
                currentProcess = process
                mainHandler.post {
                    if (!destroyed) result.success(mapOf("taskId" to id))
                }
                try {
                    process.outputStream.close()
                } catch (_: IOException) {
                }
                val outThread = Thread { pumpOutput(id, process.inputStream, "stdout") }.apply {
                    isDaemon = true
                    start()
                }
                val errThread = Thread { pumpOutput(id, process.errorStream, "stderr") }.apply {
                    isDaemon = true
                    start()
                }
                var exitCode: Int? = null
                while (true) {
                    try {
                        exitCode = process.exitValue()
                        break
                    } catch (_: IllegalThreadStateException) {
                        if (destroyed) break
                        try {
                            Thread.sleep(50)
                        } catch (_: InterruptedException) {
                            Thread.currentThread().interrupt()
                            break
                        }
                    }
                }
                outThread.join(500)
                errThread.join(500)
                val cancelled = cancelRequested
                val status = when {
                    cancelled && exitCode != null -> "cancelled"
                    cancelled && exitCode == null -> "unknown"
                    exitCode == 0 -> "succeeded"
                    exitCode != null -> "failed"
                    else -> "unknown"
                }
                val message = when (status) {
                    "cancelled" -> "任务已取消。"
                    "unknown" -> "任务结果未知；不会自动重试。"
                    "failed" -> "Linux 任务失败，请查看标准错误。"
                    else -> ""
                }
                finishTask(id, status, exitCode, message)
            }
        } catch (_: RuntimeException) {
            resetTask()
            result.error("task_unavailable", "无法启动 Linux 任务", null)
        }
    }

    private fun finishTask(id: String, status: String, exitCode: Int?, message: String) {
        mainHandler.post {
            if (!destroyed) {
                methods.invokeMethod(
                    "taskEvent",
                    mapOf(
                        "taskId" to id,
                        "type" to "done",
                        "status" to status,
                        "exitCode" to exitCode,
                        "message" to message,
                        "rootUsed" to true,
                        "runsAsAppUid" to true,
                        "mounts" to ChrootRules.MOUNTS,
                    ),
                )
            }
            if (currentTaskId == id) resetTask()
        }
    }

    private fun pumpOutput(id: String, stream: InputStream, name: String) {
        var sent = 0
        var truncated = false
        try {
            stream.bufferedReader(Charsets.UTF_8).use { reader ->
                val buffer = CharArray(1024)
                while (true) {
                    val count = reader.read(buffer)
                    if (count < 0) break
                    if (sent >= MAX_TASK_OUTPUT_CHARS) {
                        if (!truncated) {
                            truncated = true
                            postOutput(id, name, "\n[输出过长，已截断]\n")
                        }
                        continue
                    }
                    val remaining = MAX_TASK_OUTPUT_CHARS - sent
                    val text = String(buffer, 0, minOf(count, remaining))
                    sent += text.length
                    postOutput(id, name, text)
                }
            }
        } catch (_: IOException) {
        }
    }

    private fun postOutput(id: String, stream: String, text: String) {
        mainHandler.post {
            if (!destroyed) {
                methods.invokeMethod(
                    "taskEvent",
                    mapOf(
                        "taskId" to id,
                        "type" to "output",
                        "stream" to stream,
                        "text" to text,
                    ),
                )
            }
        }
    }

    private fun readInto(stream: InputStream, target: StringBuilder) {
        try {
            stream.bufferedReader(Charsets.UTF_8).use { reader ->
                val buffer = CharArray(1024)
                while (true) {
                    val count = reader.read(buffer)
                    if (count < 0) break
                    synchronized(target) {
                        if (target.length < 65_536) target.append(buffer, 0, count)
                    }
                }
            }
        } catch (_: IOException) {
        }
    }

    private fun resetTask() {
        taskRunning = false
        currentTaskId = null
        currentProcess = null
        currentTaskCommand = null
        currentTaskWorkdir = null
        cancelRequested = false
    }

    private fun environment(): Map<String, Any?> {
        val result = RootfsInstaller.environment(context.filesDir).toMutableMap()
        result["taskRunning"] = taskRunning
        result["taskCommand"] = currentTaskCommand
        result["taskWorkingDirectory"] = currentTaskWorkdir
        return result
    }

    private fun kill(process: Process) {
        try {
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
        methods.setMethodCallHandler(null)
        currentProcess?.let { kill(it) }
        fixedProcess?.let { kill(it) }
        currentProcess = null
        fixedProcess = null
        taskExecutor.shutdownNow()
        ioExecutor.shutdownNow()
    }

    companion object {
        private const val MAX_TASK_OUTPUT_CHARS = 128 * 1024
    }
}
