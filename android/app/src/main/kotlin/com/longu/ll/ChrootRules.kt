package com.longu.ll

import java.util.UUID

/**
 * Pure chroot policy: fixed support probe, shell quoting, working-directory
 * validation and the root wrapper used to start a chroot command. The user
 * command is always executed inside the chroot as the app UID ("dragon"),
 * never as Root; Root is only used for the minimal mounts and chroot start.
 */
object ChrootRules {
    const val SUPPORT_COMMAND =
        "id -u; uname -m; echo \"CHROOT=\$(command -v chroot || true)\"; " +
            "echo \"MOUNT=\$(command -v mount || true)\"; echo \"UMOUNT=\$(command -v umount || true)\"; " +
            "echo \"MKNOD=\$(command -v mknod || true)\""
    const val SUPPORT_DISPLAY = "su -c '$SUPPORT_COMMAND'"
    const val SUPPORT_TIMEOUT_MS = 60_000L
    const val MAX_COMMAND_LENGTH = 32_768
    const val MAX_OUTPUT_CHARS = 16_000
    const val USER = "dragon"
    const val PROJECTS_ROOT = "/home/dragon/projects"

    val MOUNTS = mounts(false)
    val INTERACTIVE_MOUNTS = mounts(true)

    private fun mounts(interactive: Boolean) = buildList {
        add("/proc（procfs，进程信息）")
        add("/tmp（tmpfs，临时文件）")
        if (interactive) {
            add("/dev（临时 tmpfs，创建 null、zero、random、urandom、tty 和 ptmx 链接）")
            add("/dev/pts（独立 devpts newinstance，不复用宿主终端）")
        } else {
            add("/dev（临时 tmpfs，仅创建 null、zero、random、urandom 四个字符设备）")
        }
        add("/home/dragon/projects（绑定应用内部项目目录）")
    }

    fun parseSupport(
        exitCode: Int?,
        stdout: String,
        stderr: String,
        timedOut: Boolean,
    ): Map<String, Any?> {
        val out = sanitize(stdout).trim()
        val err = sanitize(stderr).trim()
        val lines = out.lines().map { it.trim() }
        val uid = lines.getOrNull(0)?.toIntOrNull()
        val machine = lines.getOrNull(1)?.takeIf { it.isNotEmpty() }
        val values = HashMap<String, String>()
        for (line in lines) {
            val equals = line.indexOf('=')
            if (equals > 0) {
                values[line.substring(0, equals).trim()] = line.substring(equals + 1).trim()
            }
        }
        val chrootPath = values["CHROOT"]?.takeIf { it.isNotEmpty() }
        val mountPath = values["MOUNT"]?.takeIf { it.isNotEmpty() }
        val umountPath = values["UMOUNT"]?.takeIf { it.isNotEmpty() }
        val mknodPath = values["MKNOD"]?.takeIf { it.isNotEmpty() }
        val output = truncate(listOf(out, err).filter { it.isNotEmpty() }.joinToString("\n"))
        val status = when {
            timedOut -> "timeout"
            exitCode == null -> "error"
            exitCode != 0 -> "denied"
            uid == 0 -> "granted"
            uid != null -> "notRoot"
            else -> "error"
        }
        val archOk = machine == "aarch64" || machine == "arm64"
        val commandsOk = chrootPath != null && mountPath != null && umountPath != null && mknodPath != null
        val message = when (status) {
            "timeout" -> "等待 Root 授权超时，结果未知；不会自动重试。"
            "denied" -> "su 未授权或检查命令失败。"
            "notRoot" -> "su 返回的 UID 不是 0，未获得 Root。"
            "granted" -> when {
                archOk && commandsOk -> "Root、ARM64 与 chroot 所需命令均可用。尚未测试挂载或创建设备的权限。"
                !archOk -> "Root 可用，但架构不是 ARM64（$machine），不能启动本项目的 Ubuntu ARM64 rootfs。"
                else -> "Root 可用，但缺少 chroot、mount、umount 或 mknod 命令；请查看输出。"
            }
            else -> "无法解析 chroot 支持检查结果。"
        }
        return mapOf(
            "status" to status,
            "command" to SUPPORT_DISPLAY,
            "uid" to uid,
            "machine" to machine,
            "chrootPath" to chrootPath,
            "mountPath" to mountPath,
            "umountPath" to umountPath,
            "mknodPath" to mknodPath,
            "exitCode" to exitCode,
            "output" to output,
            "message" to message,
        )
    }

    fun supportUnavailable(message: String): Map<String, Any?> = mapOf(
        "status" to "unavailable",
        "command" to SUPPORT_DISPLAY,
        "uid" to null,
        "machine" to null,
        "chrootPath" to null,
        "mountPath" to null,
        "umountPath" to null,
        "mknodPath" to null,
        "exitCode" to null,
        "output" to "",
        "message" to message,
    )

    fun sanitize(value: String): String =
        value.filter { it == '\n' || it == '\t' || it.code >= 32 }

    fun truncate(value: String): String {
        if (value.length <= MAX_OUTPUT_CHARS) return value
        val end = if (value[MAX_OUTPUT_CHARS - 1].isHighSurrogate()) MAX_OUTPUT_CHARS - 1 else MAX_OUTPUT_CHARS
        return value.take(end) + "…"
    }

    fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"

    fun normalizeRelativeWorkdir(raw: String): String {
        if (raw.length > 1024) throw IllegalArgumentException("工作目录过长")
        if (raw.indexOf('\u0000') >= 0) throw IllegalArgumentException("工作目录包含非法字符")
        if (raw.startsWith("/")) throw IllegalArgumentException("工作目录必须相对于项目目录")
        val parts = ArrayList<String>()
        for (part in raw.split('/')) {
            when (part) {
                "", "." -> {}
                ".." -> throw IllegalArgumentException("工作目录不能包含 ..")
                else -> parts.add(part)
            }
        }
        return if (parts.isEmpty()) "." else parts.joinToString("/")
    }

    fun absoluteWorkdir(raw: String): String {
        val relative = normalizeRelativeWorkdir(raw)
        return if (relative == ".") PROJECTS_ROOT else "$PROJECTS_ROOT/$relative"
    }

    internal fun inputName(taskId: UUID) = ".dragonbone-pty-$taskId"

    fun innerCommand(command: String, workdir: String, ptyTaskId: UUID? = null): String {
        if (command.isBlank()) throw IllegalArgumentException("命令不能为空")
        if (command.length > MAX_COMMAND_LENGTH) throw IllegalArgumentException("命令过长")
        if (command.indexOf('\u0000') >= 0) throw IllegalArgumentException("命令包含非法字符")
        val directory = absoluteWorkdir(workdir)
        val cd = "cd ${quote(directory)} && "
        if (ptyTaskId == null) return cd + "exec /bin/sh -c ${quote(command)} </dev/null"
        // This shell is launched only AFTER setpriv. Neither su nor the root
        // wrapper reads the FIFO. Unlink before starting any user-supplied code.
        val input = quote("/${inputName(ptyTaskId)}")
        return cd + "exec <$input && /usr/bin/unlink $input && " +
            "exec /usr/bin/script -q -e -E never -c ${quote(command)} /dev/null"
    }

    // Recheck the fixed paths on teardown too. Older builds (through #54)
    // could also leave individual device binds behind.
    private fun StringBuilder.appendCleanup() {
        appendLine("cleanup() {")
        appendLine("  for p in \"\$ROOTFS\" \"\$ROOTFS/home\" \"\$ROOTFS/home/dragon\" \"\$ROOTFS/home/dragon/projects\" \"\$ROOTFS/dev\" \"\$ROOTFS/dev/pts\" \"\$ROOTFS/tmp\" \"\$ROOTFS/proc\"; do")
        appendLine("    if [ -L \"\$p\" ]; then echo '挂载路径为符号链接，已停止清理。' >&2; return 1; fi")
        appendLine("  done")
        appendLine("  umount \"\$ROOTFS/home/dragon/projects\" 2>/dev/null || true")
        appendLine("  umount \"\$ROOTFS/dev/pts\" 2>/dev/null || true")
        appendLine("  for d in null zero random urandom; do")
        appendLine("    [ -L \"\$ROOTFS/dev/\$d\" ] || umount \"\$ROOTFS/dev/\$d\" 2>/dev/null || true")
        appendLine("  done")
        appendLine("  umount \"\$ROOTFS/dev\" 2>/dev/null || true")
        appendLine("  umount \"\$ROOTFS/tmp\" 2>/dev/null || true")
        appendLine("  umount \"\$ROOTFS/proc\" 2>/dev/null || true")
        // An absent mount and a busy mount both make umount fail. Verify in
        // the wrapper's own namespace without forwarding any mount table data.
        appendLine("  while read -r source point rest; do")
        appendLine("    case \"\$point\" in")
        appendLine("      \"\$ROOTFS/home/dragon/projects\"|\"\$ROOTFS/dev\"|\"\$ROOTFS/dev/\"*|\"\$ROOTFS/tmp\"|\"\$ROOTFS/proc\")")
        appendLine("        echo '仍有挂载点正在使用，清理未完成。' >&2; return 1;;")
        appendLine("    esac")
        appendLine("  done < /proc/self/mounts || return 1")
        appendLine("}")
    }

    fun buildWrapper(
        rootfsPath: String,
        projectsPath: String,
        command: String,
        workdir: String,
        appUid: Int,
        appGid: Int,
        interactive: Boolean = false,
        taskId: UUID = UUID.randomUUID(),
    ): String {
        if (appUid <= 0 || appGid <= 0) {
            throw IllegalArgumentException("应用 UID/GID 无效，拒绝以 Root 身份运行命令")
        }
        val inner = innerCommand(command, workdir, taskId.takeIf { interactive })
        val rootfs = quote(rootfsPath)
        val projects = quote(projectsPath)
        val commandArgument = quote(inner)
        // Suppress the default Bash and Node REPL histories as well as the
        // script transcript. Programs may still implement their own logging.
        val history = if (interactive) " HISTFILE=/dev/null HISTSIZE=0 NODE_REPL_HISTORY=" else ""
        return buildString {
            appendLine("set -e")
            appendLine("ROOTFS=$rootfs")
            appendLine("PROJECTS=$projects")
            appendLine("fail() { echo \"chroot 准备失败：\$1；未执行用户命令。\" >&2; exit 1; }")
            appendLine("[ ! -L \"\$PROJECTS\" ] || fail '项目目录为符号链接'")
            appendLine("command -v mknod >/dev/null || fail '缺少 mknod'")
            appendCleanup()
            appendLine("cleanup || fail '清理旧挂载'")
            // Keep the original command exit code even when teardown fails.
            appendLine("trap 'cleanup || echo \"请检查残留挂载。\" >&2' EXIT")
            appendLine("mkdir -p \"\$PROJECTS\" || fail '准备项目目录'")
            appendLine("mkdir -p \"\$ROOTFS/proc\" \"\$ROOTFS/tmp\" \"\$ROOTFS/dev\" \"\$ROOTFS/home/dragon/projects\" || fail '准备挂载目录'")
            appendLine("mount -t proc proc \"\$ROOTFS/proc\" || fail '挂载 /proc'")
            appendLine("mount -t tmpfs -o mode=1777,size=64m tmpfs \"\$ROOTFS/tmp\" || fail '挂载 /tmp'")
            // Android Toybox may treat character-device binds as loop images.
            // Use a task-local tmpfs, not the host /dev or persistent nodes.
            appendLine("mount -t tmpfs -o nosuid,noexec,dev,mode=0755,size=1m tmpfs \"\$ROOTFS/dev\" || fail '挂载 /dev tmpfs'")
            for ((name, minor) in listOf("null" to 3, "zero" to 5, "random" to 8, "urandom" to 9)) {
                appendLine("mknod -m 666 \"\$ROOTFS/dev/$name\" c 1 $minor || fail '创建 /dev/$name (mknod)'")
            }
            if (interactive) {
                // Refuse a missing private instance; never bind the host /dev or
                // use its ptmx as a fallback. The link lives on this task's tmpfs.
                appendLine("mkdir \"\$ROOTFS/dev/pts\" || fail '准备 /dev/pts'")
                appendLine("mount -t devpts -o newinstance,nosuid,noexec,dev,ptmxmode=0666,mode=0600 devpts \"\$ROOTFS/dev/pts\" || fail '挂载独立 /dev/pts'")
                appendLine("ln -s pts/ptmx \"\$ROOTFS/dev/ptmx\" || fail '创建 /dev/ptmx'")
                appendLine("mknod -m 666 \"\$ROOTFS/dev/tty\" c 5 0 || fail '创建 /dev/tty (mknod)'")
            }
            appendLine("mount -o bind \"\$PROJECTS\" \"\$ROOTFS/home/dragon/projects\" || fail '绑定项目目录'")
            appendLine("chroot \"\$ROOTFS\" /usr/bin/setpriv --reuid $appUid --regid $appGid --clear-groups --no-new-privs /usr/bin/env -i HOME=/home/dragon PATH=/home/dragon/.local/node/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin TERM=dumb LANG=C.UTF-8$history /bin/sh -c $commandArgument")
        }
    }

    fun cleanupWrapper(rootfsPath: String): String = buildString {
        appendLine("set -e")
        appendLine("ROOTFS=${quote(rootfsPath)}")
        appendCleanup()
        appendLine("cleanup")
    }
}
