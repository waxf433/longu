package com.longu.ll

import java.util.Locale
import org.junit.Assert.*
import org.junit.Test

class VoiceRulesTest {
    private fun args(id: Any? = "turn-1", text: Any? = "你好", rate: Any? = 1.0) =
        mapOf("id" to id, "text" to text, "rate" to rate)

    private fun rejected(arguments: Any?, limit: Int = 4000) {
        try {
            VoiceRules.speech(arguments, limit)
            fail("Expected invalid speech")
        } catch (_: IllegalArgumentException) { }
    }

    @Test fun validRatesAndExactUtf16LimitArePreserved() {
        assertEquals(0.5f, VoiceRules.speech(args(rate = 0.5), 2).rate)
        assertEquals(2f, VoiceRules.speech(args(rate = 2), 2).rate)
        assertEquals("😀", VoiceRules.speech(args(text = "😀"), 2).text)
        rejected(args(text = "😀"), 1)
        rejected(args(text = "你好啊"), 2)
    }

    @Test fun invalidIdsTextAndSurrogatesAreRejected() {
        rejected(null)
        for (id in listOf(null, 1, "", "  ", "a\nb", "x".repeat(129), "\uD800")) rejected(args(id = id))
        for (text in listOf(null, 1, "", " \n", "\uD800", "\uDC00", "a\uD800x")) rejected(args(text = text))
    }

    @Test fun invalidRatesAreNeverClampedOrDefaulted() {
        for (rate in listOf(null, "1.0", Double.NaN, Double.POSITIVE_INFINITY,
            Double.NEGATIVE_INFINITY, 0.49, 2.01, -1, 0)) rejected(args(rate = rate))
    }

    private fun voice(name: String, locale: String, network: Boolean = false, vararg features: String) =
        VoiceRules.InstalledVoice(name, Locale.forLanguageTag(locale), network, features.toSet())

    @Test fun onlyInstalledOfflineChineseVoicesCanBeSelected() {
        assertNull(VoiceRules.chooseVoice(listOf(voice("english", "en-US"),
            voice("network", "zh-CN", true), voice("missing", "zh-CN", false, "notInstalled"))))
        assertNull(VoiceRules.chooseVoice(listOf(voice("missing-case", "zh-CN", false, "NOTINSTALLED"))))
        assertNull(VoiceRules.chooseVoice(emptyList()))
    }

    @Test fun chineseMainlandThenSimplifiedThenOtherChineseAndStableNameOrder() {
        val traditional = voice("traditional", "zh-TW")
        val simplified = voice("simplified", "zh-Hans-SG")
        val mainland = voice("mainland", "zh-CN")
        assertEquals(mainland, VoiceRules.chooseVoice(listOf(traditional, simplified, mainland)))
        assertEquals(simplified, VoiceRules.chooseVoice(listOf(traditional, simplified)))
        assertEquals(traditional, VoiceRules.chooseVoice(listOf(traditional)))
        assertEquals("a", VoiceRules.chooseVoice(listOf(voice("z", "zh-CN"), voice("a", "zh-CN")))?.name)
    }
}
