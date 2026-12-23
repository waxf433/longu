package com.longu.ll

import java.net.URI

/** Only documented navigation targets; never pass arbitrary deep links or credentials. */
internal object HarnessDestinations {
    const val GO_PACKAGE = "io.github.ccch1mneyyy.dsh_app"

    fun resolve(page: String, root: String?): String? = when (page) {
        "engine", "remote", "plugins" -> "dshgo://open/$page"
        "web" -> webRoot(root)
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
