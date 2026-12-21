package com.longu.ll

import java.util.Locale

/** Platform-independent validation; never truncate text or silently change the requested rate. */
internal object VoiceRules {
    data class Speech(val id: String, val text: String, val rate: Float)
    data class InstalledVoice(
        val name: String,
        val locale: Locale,
        val networkRequired: Boolean,
        val features: Set<String> = emptySet(),
    )

    fun speech(arguments: Any?, maxLength: Int): Speech {
        val args = arguments as? Map<*, *> ?: throw IllegalArgumentException("朗读参数无效")
        val id = args["id"] as? String ?: throw IllegalArgumentException("朗读编号无效")
        require(id.isNotBlank() && id.length <= 128 && id.none { it.isISOControl() } && validUtf16(id)) {
            "朗读编号无效"
        }
        val text = args["text"] as? String ?: throw IllegalArgumentException("朗读内容无效")
        require(text.isNotBlank() && validUtf16(text)) { "朗读内容为空或包含无效字符" }
        require(text.length <= maxLength) { "单次朗读内容过长，请分段朗读" }
        val rate = (args["rate"] as? Number)?.toDouble() ?: throw IllegalArgumentException("朗读语速无效")
        require(rate.isFinite() && rate in 0.5..2.0) { "朗读语速须在 0.5 到 2 之间" }
        return Speech(id, text, rate.toFloat())
    }

    fun chooseVoice(voices: Collection<InstalledVoice>): InstalledVoice? = voices
        .filter { it.locale.language == "zh" && !it.networkRequired &&
            it.features.none { feature -> feature.equals("notInstalled", ignoreCase = true) } }
        .sortedWith(compareBy<InstalledVoice> {
            when {
                it.locale.country == "CN" -> 0
                it.locale.script == "Hans" -> 1
                else -> 2
            }
        }.thenBy { it.name })
        .firstOrNull()

    private fun validUtf16(text: String): Boolean {
        var index = 0
        while (index < text.length) {
            val char = text[index++]
            if (char.isHighSurrogate()) {
                if (index >= text.length || !text[index++].isLowSurrogate()) return false
            } else if (char.isLowSurrogate()) return false
        }
        return true
    }
}
