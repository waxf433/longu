package com.longu.ll

import java.net.URI

/** Only documented navigation targets; never pass arbitrary deep links or credentials. */
internal object HarnessDestinations {
    const val GO_PACKAGE = "io.github.ccch1mneyyy.dsh_app"

    // Match the curated built-in directory. Arbitrary URI schemes, query strings,
    // credentials, aliases and arbitrary browser targets cannot cross this bridge.
    private val marketLinks = setOf(
        "https://github.com/a961282799-crypto/dsh-island-go",
        "https://github.com/bruc3van/dsh-market-pro",
        "https://github.com/luweiyabo/dsh-whale-pet",
        "https://github.com/vercel-labs/skills/tree/HEAD/skills/find-skills",
        "https://github.com/vercel-labs/agent-skills/tree/HEAD/skills/web-design-guidelines",
        "https://github.com/anthropics/skills/tree/HEAD/skills/pdf",
        "https://github.com/upstash/context7",
        "https://github.com/github/github-mcp-server",
        "https://github.com/makenotion/notion-mcp-server",
        "https://github.com/yetone/magpie",
        "https://github.com/bruc3van/dsh-market-pro/tree/9d35a503de12f15402251be7ff961d1b69e57162",
        "https://dsh-market-pro.com/",
    )

    fun resolve(page: String, root: String?): String? = when (page) {
        "engine", "remote", "plugins", "models" -> "dshgo://open/$page"
        "web" -> webRoot(root)
        "marketLink" -> root?.takeIf { it in marketLinks }
        else -> null
    }

    private fun webRoot(raw: String?): String? {
        if (raw == null || raw.length !in 1..512) return null
        val uri = runCatching { URI(raw) }.getOrNull() ?: return null
        val host = uri.host ?: return null
        if (uri.scheme != "https" && !(uri.scheme == "http" && host == "127.0.0.1")) return null
        if (uri.port != -1 && uri.port !in 1..65535) return null
        if ('%' in host || ':' in host) return null
        val port = if (uri.port == -1) "" else ":${uri.port}"
        val origin = "${uri.scheme}://$host$port/"
        return origin.takeIf { raw == origin || raw == origin.dropLast(1) }
    }
}
