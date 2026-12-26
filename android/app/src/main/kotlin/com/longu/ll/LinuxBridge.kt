package com.longu.ll

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.system.Os
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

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
    @Volatile private var activeTask: Task? = null
    @Volatile private var maintenanceRunning = false

    private class Task(val command: String, val workdir: String, val interactive: Boolean) {
        val uuid = UUID.randomUUID()
        val id = uuid.toString()
        @Volatile var cancelRequested = false
        @Volatile var input: PtyInput? = null
        @Volatile var process: Process? = null
    }

    private val busy get() = activeTask != null || maintenanceRunning

    init {
        methods.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getEnvironment" -> runIo(result) {
                environment()
            }
            "installRootfs" -> {
                if (busy) {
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
                runIo(result, exclusive = true) {
                    val archive = File(File(context.filesDir, "linux/downloads"), fileName)
                    RootfsInstaller.install(context.filesDir, archive, version, sha256, sourceUrl)
                    environment()
                }
            }
            "uninstallRootfs" -> {
                if (busy) {
                    result.error("linux_busy", "已有 Linux 操作正在进行", null)
                    return
                }
                val deleteProjects = (call.arguments as? Map<*, *>)?.get("deleteProjects") as? Boolean ?: false
                runIo(result, exclusive = true) {
                    val removed = RootfsInstaller.uninstall(context.filesDir, deleteProjects)
                    mapOf(
                        "removed" to removed,
                        "environment" to environment(),
                    )
                }
            }
            "checkChrootSupport" -> {
                if (busy) {
                    result.error("support_busy", "已有 chroot 操作正在进行", null)
                    return
                }
                runIo(result, exclusive = true) {
                    val raw = runFixedSu(ChrootRules.SUPPORT_COMMAND, ChrootRules.SUPPORT_TIMEOUT_MS)
                    if (raw.unavailable) {
                        ChrootRules.supportUnavailable("未找到可用的 su。Root 管理器可能未安装或未授权。")
                    } else {
                        ChrootRules.parseSupport(raw.exitCode, raw.stdout, raw.stderr, raw.timedOut)
                    }
                }
            }
            "cleanupChroot" -> {
                if (busy) {
                    result.error("support_busy", "已有 Linux 任务或 chroot 操作正在进行", null)
                    return
                }
                runIo(result, exclusive = true) {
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
            "runChrootCommand", "startInteractive" -> startTask(call, result)
            "writeTaskInput" -> writeTaskInput(call, result)
            "installNode" -> {
                if (busy) {
                    result.error("linux_busy", "已有 Linux 操作正在进行", null)
                    return
                }
                runIo(result, exclusive = true) {
                    NodeRuntime.install(context.filesDir)
                    environment()
                }
            }
            "cancelTask" -> {
                val id = (call.arguments as? Map<*, *>)?.get("taskId") as? String
                val task = activeTask
                if (task == null || id != task.id) {
                    result.success(
                        mapOf("status" to "unknown", "message" to "没有匹配的运行中任务"),
                    )
                } else {
                    task.cancelRequested = true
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
        exclusive: Boolean = false,
        block: () -> Any?,
    ) {
        // Reserve on the channel thread, before queuing work on the I/O executor.
        if (exclusive) maintenanceRunning = true
        try {
            ioExecutor.execute {
                var value: Any? = null
                var error: Exception? = null
                try {
                    if (destroyed) return@execute
                    value = block()
                } catch (exception: Exception) {
                    error = exception
                } finally {
                    if (exclusive) maintenanceRunning = false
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
            if (exclusive) maintenanceRunning = false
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
        val stdout = StringBuilder()
        val stderr = StringBuilder()
        val run = LinuxProcess.run(process, 65_536, timeoutMs = timeoutMs) { stream, text ->
            if (stream == "stdout") stdout.append(text) else stderr.append(text)
        }
        return SuRun(run.exitCode.takeIf { run.outputComplete }, stdout.toString(), stderr.toString(), run.timedOut, false)
    }

    private fun writeTaskInput(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val id = args?.get("taskId") as? String
        val text = args?.get("text") as? String
        if (id.isNullOrBlank() || text == null || !PtyInput.valid(text)) {
            result.error("invalid_args", "需要任务 ID 和 1 至 4096 个不含 NUL 的输入字符。", null)
            return
        }
        val task = activeTask
        val input = task?.input
        if (task == null || task.id != id || input == null || task.cancelRequested) {
            result.error("task_input_unavailable", "没有匹配的运行中交互任务，未写入。", null)
            return
        }
        // Pin the original task before queuing; recheck it on the I/O thread.
        runIo(result) {
            input.write(id, text) {
                !destroyed && activeTask === task && task.input === input &&
                    !task.cancelRequested && task.process?.isAlive == true
            }
        }
    }

    private fun startTask(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<Any?, Any?>()
        val command = args["command"] as? String
        val workdir = args["workingDirectory"] as? String
        val explicitPty = call.method == "startInteractive"
        if ((args.containsKey("interactive") && args["interactive"] !is Boolean) ||
            (explicitPty && args["interactive"] == false)
        ) {
            result.error("invalid_args", "无效的交互终端参数", null)
            return
        }
        val interactive = explicitPty || args["interactive"] == true
        if (command.isNullOrBlank() || workdir == null) {
            result.error("invalid_args", "缺少命令或工作目录", null)
            return
        }
        if (busy) {
            result.error("task_busy", "已有 Linux 任务或 chroot 操作正在进行", null)
            return
        }
        val linux = File(context.filesDir, "linux")
        val rootfs = File(linux, "rootfs")
        val task: Task
        val script = try {
            task = Task(command, ChrootRules.normalizeRelativeWorkdir(workdir), interactive)
            ChrootRules.buildWrapper(
                rootfs.absolutePath,
                File(linux, "projects").absolutePath,
                command,
                task.workdir,
                android.os.Process.myUid(),
                Os.getgid(),
                interactive = interactive,
                taskId = task.uuid,
            )
        } catch (error: IllegalArgumentException) {
            result.error("invalid_command", error.message ?: "参数无效", null)
            return
        }
        activeTask = task
        fun launchFailed(code: String, message: String) {
            mainHandler.post {
                if (activeTask === task) activeTask = null
                if (!destroyed) result.error(code, message, null)
            }
        }
        try {
            taskExecutor.execute {
                if (destroyed) return@execute
                val input = try {
                    if (!File(rootfs, "bin/bash").isFile) {
                        launchFailed("rootfs_missing", "尚未安装 Linux 环境")
                        return@execute
                    }
                    File(linux, "projects").mkdirs()
                    if (interactive) {
                        check(File(rootfs, "usr/bin/script").isFile && File(rootfs, "usr/bin/unlink").isFile)
                        PtyFifo.open(rootfs, task.uuid)
                    } else null
                } catch (_: Exception) {
                    if (interactive) {
                        launchFailed("pty_unavailable", "无法准备交互终端或私有输入管道，未启动命令。")
                    } else {
                        launchFailed("task_unavailable", "无法准备 Linux 环境，未启动命令。")
                    }
                    return@execute
                }
                val run = try {
                    if (destroyed) return@execute
                    val process = try {
                        ProcessBuilder("su", "-c", script).start()
                    } catch (_: IOException) {
                        launchFailed("su_unavailable", "未找到可用的 su，无法启动 chroot。")
                        return@execute
                    } catch (_: SecurityException) {
                        launchFailed("su_denied", "系统拒绝启动 su，无法启动 chroot。")
                        return@execute
                    }
                    task.process = process
                    task.input = input
                    mainHandler.post {
                        if (!destroyed) result.success(mapOf("taskId" to task.id, "interactive" to interactive))
                    }
                    LinuxProcess.run(
                        process, MAX_TASK_OUTPUT_CHARS, cancel = { task.cancelRequested || destroyed },
                    ) { stream, text ->
                        postOutput(task.id, stream, text)
                    }
                } finally {
                    task.input = null
                    task.process = null
                    try {
                        input?.close()
                    } catch (_: Exception) {
                        postOutput(task.id, "stderr", "交互终端输入管道清理未完成。\n")
                    }
                }
                val status = when {
                    run.exitCode == null -> "unknown"
                    run.exitCode == 0 -> "succeeded"
                    else -> "failed"
                }
                val message = when {
                    run.stopRequested -> "已请求停止，但无法确认命令是否结束。结果未知，不会自动重试。"
                    status == "unknown" -> "任务结果未知；不会自动重试。"
                    !run.outputComplete -> "进程已退出，输出可能不完整。"
                    status == "failed" -> "Linux 任务失败，请查看标准错误。"
                    else -> ""
                }
                finishTask(task, status, run.exitCode, message)
            }
        } catch (_: RuntimeException) {
            activeTask = null
            result.error("task_unavailable", "无法启动 Linux 任务", null)
        }
    }

    private fun finishTask(task: Task, status: String, exitCode: Int?, message: String) {
        mainHandler.post {
            if (activeTask !== task) return@post
            activeTask = null
            if (!destroyed) {
                methods.invokeMethod(
                    "taskEvent",
                    mapOf(
                        "taskId" to task.id,
                        "type" to "done",
                        "interactive" to task.interactive,
                        "status" to status,
                        "exitCode" to exitCode,
                        "message" to message,
                        "rootUsed" to true,
                        "runsAsAppUid" to true,
                        "mounts" to if (task.interactive) ChrootRules.INTERACTIVE_MOUNTS else ChrootRules.MOUNTS,
                    ),
                )
            }
        }
    }

    private fun postOutput(id: String, stream: String, text: String) {
        mainHandler.post {
            if (!destroyed && activeTask?.id == id) {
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

    private fun environment(): Map<String, Any?> {
        val result = RootfsInstaller.environment(context.filesDir).toMutableMap()
        result.putAll(NodeRuntime.state(context.filesDir))
        val task = activeTask
        result["taskRunning"] = task != null
        result["taskCommand"] = task?.command
        result["taskWorkingDirectory"] = task?.workdir
        return result
    }

    fun destroy() {
        destroyed = true
        methods.setMethodCallHandler(null)
        taskExecutor.shutdownNow()
        ioExecutor.shutdownNow()
    }

    companion object {
        private const val MAX_TASK_OUTPUT_CHARS = 128 * 1024
    }
}

/** Owns one wrapper process. Its stdin is never the interactive input channel. */
internal object LinuxProcess {
    data class Result(
        val exitCode: Int?,
        val timedOut: Boolean = false,
        val stopRequested: Boolean = false,
        val outputComplete: Boolean = false,
    )

    fun run(
        process: Process,
        maxChars: Int,
        timeoutMs: Long? = null,
        cancel: () -> Boolean = { false },
        drainMs: Long = 1_500,
        emit: (String, String) -> Unit,
    ): Result {
        val drained = CountDownLatch(2)
        val readFailed = AtomicBoolean()
        val gate = Any()
        var accepting = true
        fun pump(stream: InputStream, name: String) = Thread({
            try {
                readOutput(stream, maxChars) { text ->
                    synchronized(gate) { if (accepting) emit(name, text) }
                }
            } catch (_: IOException) {
                readFailed.set(true)
            } finally {
                drained.countDown()
            }
        }, "linux-$name").apply {
            isDaemon = true
            start()
        }
        try {
            process.outputStream.close()
            pump(process.inputStream, "stdout")
            pump(process.errorStream, "stderr")
            if (timeoutMs != null) {
                process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)
            } else {
                while (process.isAlive && !cancel()) {
                    if (process.waitFor(100, TimeUnit.MILLISECONDS)) break
                }
            }
            // An exit observed before signalling wins over a late cancel/timeout.
            // Stopping the su wrapper cannot certify what happened to its child.
            val stopped = process.isAlive
            val code = if (stopped) null else process.exitValue()
            if (stopped) {
                process.destroy()
                if (!process.waitFor(300, TimeUnit.MILLISECONDS) && process.isAlive) process.destroyForcibly()
            }
            val complete = drained.await(drainMs, TimeUnit.MILLISECONDS) && !readFailed.get()
            return Result(
                exitCode = code,
                timedOut = stopped && timeoutMs != null,
                stopRequested = stopped && timeoutMs == null,
                outputComplete = complete,
            )
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return Result(null)
        } catch (_: Exception) {
            return Result(null)
        } finally {
            // A descendant can inherit an output pipe. Never post after done or
            // mutate fixed-command output after handing it back to the caller.
            synchronized(gate) { accepting = false }
            runCatching { if (process.isAlive) process.destroyForcibly() }
            if (drained.count != 0L) {
                runCatching { process.inputStream.close() }
                runCatching { process.errorStream.close() }
            }
        }
    }

    internal fun readOutput(stream: InputStream, maxChars: Int, emit: (String) -> Unit) {
        stream.bufferedReader(Charsets.UTF_8).use { reader ->
            val buffer = CharArray(4096)
            var carry = 0
            var remaining = maxChars
            while (true) {
                val read = reader.read(buffer, carry, buffer.size - carry)
                if (read < 0) break
                if (remaining < 0) continue // Drain both pipes even after the display limit.
                val count = carry + read
                var end = minOf(remaining, count)
                // Each MethodChannel event is separately encoded as UTF-8.
                if (end > 0 && buffer[end - 1].isHighSurrogate()) end--
                if (end > 0) emit(String(buffer, 0, end))
                if (count > remaining) {
                    emit("\n[输出过长，已截断]\n")
                    remaining = -1
                    carry = 0
                } else {
                    remaining -= end
                    carry = count - end
                    if (carry != 0) buffer[0] = buffer[end]
                }
            }
        }
    }
}
