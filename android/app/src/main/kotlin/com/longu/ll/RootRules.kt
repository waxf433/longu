package com.longu.ll

/**
 * Pure Root-broker policy and result parsing. Keep this file free of Android
 * imports so it can run in plain JVM unit tests.
 */
object RootRules {
    const val PROBE_COMMAND = "id -u; uname -m"
    const val PROBE_DISPLAY = "su -c 'id -u; uname -m'"
    const val PROBE_TIMEOUT_MS = 60_000L
    const val MAX_OUTPUT_CHARS = 400

    data class Manager(val id: String, val name: String, val packageName: String)

    val MANAGERS: List<Manager> = listOf(
        Manager("kernelsu", "KernelSU", "me.weishu.kernelsu"),
        Manager("kernelsu_next", "KernelSU Next", "com.rifsxd.ksunext"),
        Manager("apatch", "APatch", "me.bmax.apatch"),
        Manager("magisk", "Magisk", "com.topjohnwu.magisk"),
    )

    fun classify(
        exitCode: Int?,
        stdout: String,
        stderr: String,
        timedOut: Boolean,
    ): Map<String, Any?> {
        val cleanOut = clean(stdout).trim()
        val cleanErr = clean(stderr).trim()
        val lines = cleanOut.lines().map { it.trim() }.filter { it.isNotEmpty() }
        val uid = lines.getOrNull(0)?.toIntOrNull()
        val machine = lines.getOrNull(1)
        val output = truncate(
            listOf(cleanOut, cleanErr).filter { it.isNotEmpty() }.joinToString("\n")
        )
        val status: String
        val message: String
        when {
            timedOut -> {
                status = "timeout"
                message = "等待 Root 授权超时，结果未知。请先在 Root 管理器查看授权提示，确认后再手动重试；不会自动重试。"
            }
            exitCode == null -> {
                status = "error"
                message = "su 已启动但没有返回退出状态，结果未知。"
            }
            exitCode != 0 -> {
                status = "denied"
                message = "su 未授权或命令执行失败。可稍后在 Root 管理器中检查授权记录。"
            }
            uid == 0 -> {
                status = "granted"
                message = "已获得 Root，固定只读检查返回 UID 0。"
            }
            uid != null -> {
                status = "notRoot"
                message = "su 返回的 UID 不是 0，未获得 Root。"
            }
            else -> {
                status = "error"
                message = "无法解析 su 的输出，结果未知。"
            }
        }
        return mapOf(
            "status" to status,
            "command" to PROBE_DISPLAY,
            "uid" to uid,
            "machine" to machine,
            "exitCode" to exitCode,
            "output" to output,
            "message" to message,
        )
    }

    fun unavailable(message: String): Map<String, Any?> = mapOf(
        "status" to "unavailable",
        "command" to PROBE_DISPLAY,
        "uid" to null,
        "machine" to null,
        "exitCode" to null,
        "output" to "",
        "message" to message,
    )

    private fun clean(value: String): String =
        value.filter { it == '\n' || it == '\t' || it.code >= 32 }

    private fun truncate(value: String): String =
        if (value.length <= MAX_OUTPUT_CHARS) value else value.take(MAX_OUTPUT_CHARS) + "…"
}
