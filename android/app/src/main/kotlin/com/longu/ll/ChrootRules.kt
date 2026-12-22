package com.longu.ll

/**
 * Pure chroot policy: fixed support probe, shell quoting, working-directory
 * validation and the root wrapper used to start a chroot command. The user
 * command is always executed inside the chroot as the app UID ("dragon"),
 * never as Root; Root is only used for the minimal mounts and chroot start.
 */
object ChrootRules {
    const val SUPPORT_COMMAND =
        "id -u; uname -m; echo \"CHROOT=\$(command -v chroot || true)\"; " +
            "echo \"MOUNT=\$(command -v mount || true)\"; echo \"UMOUNT=\$(command -v umount || true)\""
    const val SUPPORT_DISPLAY =
        "su -c 'id -u; uname -m; echo \"CHROOT=\$(command -v chroot || true)\"; " +
            "echo \"MOUNT=\$(command -v mount || true)\"; echo \"UMOUNT=\$(command -v umount || true)\"'"
    const val SUPPORT_TIMEOUT_MS = 60_000L
    const val MAX_COMMAND_LENGTH = 32_768
    const val MAX_OUTPUT_CHARS = 16_000
    const val USER = "dragon"
    const val PROJECTS_ROOT = "/home/dragon/projects"

    val MOUNTS: List<String> = listOf(
        "/proc（procfs，进程信息）",
        "/tmp（tmpfs，临时文件）",
        "/dev/null、/dev/zero、/dev/random、/dev/urandom（单设备绑定）",
        "/home/dragon/projects（绑定应用内部项目目录）",
    )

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
        val commandsOk = chrootPath != null && mountPath != null && umountPath != null
        val message = when (status) {
            "timeout" -> "等待 Root 授权超时，结果未知；不会自动重试。"
            "denied" -> "su 未授权或检查命令失败。"
            "notRoot" -> "su 返回的 UID 不是 0，未获得 Root。"
            "granted" -> when {
                archOk && commandsOk -> "Root、ARM64 与 chroot 所需命令均可用。"
                !archOk -> "Root 可用，但架构不是 ARM64（$machine），不能启动本项目的 Ubuntu ARM64 rootfs。"
                else -> "Root 可用，但缺少 chroot、mount 或 umount 命令；请查看输出。"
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
        "exitCode" to null,
        "output" to "",
        "message" to message,
    )

    fun sanitize(value: String): String =
        value.filter { it == '\n' || it == '\t' || it.code >= 32 }

    fun truncate(value: String): String =
        if (value.length <= MAX_OUTPUT_CHARS) value else value.take(MAX_OUTPUT_CHARS) + "…"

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

    fun innerCommand(command: String, workdir: String): String {
        if (command.isBlank()) throw IllegalArgumentException("命令不能为空")
        if (command.length > MAX_COMMAND_LENGTH) throw IllegalArgumentException("命令过长")
        if (command.indexOf('\u0000') >= 0) throw IllegalArgumentException("命令包含非法字符")
        val directory = absoluteWorkdir(workdir)
        return "cd ${quote(directory)} && exec /bin/sh -c ${quote(command)}"
    }

    fun buildWrapper(
        rootfsPath: String,
        projectsPath: String,
        command: String,
        workdir: String,
        appUid: Int,
        appGid: Int,
    ): String {
        if (appUid <= 0 || appGid <= 0) {
            throw IllegalArgumentException("应用 UID/GID 无效，拒绝以 Root 身份运行命令")
        }
        val inner = innerCommand(command, workdir)
        val rootfs = quote(rootfsPath)
        val projects = quote(projectsPath)
        val commandArgument = quote(inner)
        return buildString {
            appendLine("set -e")
            appendLine("ROOTFS=$rootfs")
            appendLine("PROJECTS=$projects")
            appendLine("cleanup() {")
            appendLine("  umount \"\$ROOTFS/home/dragon/projects\" 2>/dev/null || true")
            appendLine("  for d in null zero random urandom; do umount \"\$ROOTFS/dev/\$d\" 2>/dev/null || true; done")
            appendLine("  umount \"\$ROOTFS/tmp\" 2>/dev/null || true")
            appendLine("  umount \"\$ROOTFS/proc\" 2>/dev/null || true")
            appendLine("}")
            appendLine("trap cleanup EXIT")
            appendLine("umount \"\$ROOTFS/home/dragon/projects\" 2>/dev/null || true")
            appendLine("for d in null zero random urandom; do umount \"\$ROOTFS/dev/\$d\" 2>/dev/null || true; done")
            appendLine("umount \"\$ROOTFS/tmp\" 2>/dev/null || true")
            appendLine("umount \"\$ROOTFS/proc\" 2>/dev/null || true")
            appendLine("mkdir -p \"\$PROJECTS\"")
            appendLine("mkdir -p \"\$ROOTFS/proc\" \"\$ROOTFS/tmp\" \"\$ROOTFS/dev\" \"\$ROOTFS/home/dragon/projects\"")
            appendLine("mount -t proc proc \"\$ROOTFS/proc\"")
            appendLine("mount -t tmpfs -o mode=1777,size=64m tmpfs \"\$ROOTFS/tmp\"")
            appendLine("for d in null zero random urandom; do rm -f \"\$ROOTFS/dev/\$d\" 2>/dev/null || true; : > \"\$ROOTFS/dev/\$d\"; mount -o bind \"/dev/\$d\" \"\$ROOTFS/dev/\$d\"; done")
            appendLine("mount -o bind \"\$PROJECTS\" \"\$ROOTFS/home/dragon/projects\"")
            appendLine("chroot \"\$ROOTFS\" /usr/bin/setpriv --reuid $appUid --regid $appGid --clear-groups --no-new-privs /usr/bin/env -i HOME=/home/dragon PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin TERM=dumb LANG=C.UTF-8 /bin/sh -c $commandArgument")
        }
    }

    fun cleanupWrapper(rootfsPath: String): String = buildString {
        appendLine("set -e")
        appendLine("ROOTFS=${quote(rootfsPath)}")
        appendLine("umount \"\$ROOTFS/home/dragon/projects\" 2>/dev/null || true")
        appendLine("for d in null zero random urandom; do umount \"\$ROOTFS/dev/\$d\" 2>/dev/null || true; done")
        appendLine("umount \"\$ROOTFS/tmp\" 2>/dev/null || true")
        appendLine("umount \"\$ROOTFS/proc\" 2>/dev/null || true")
        appendLine("true")
    }
}
