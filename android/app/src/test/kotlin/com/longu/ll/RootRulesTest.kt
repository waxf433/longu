package com.longu.ll

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RootRulesTest {
    @Test
    fun grantedProbeReportsUidArchitectureAndFixedCommand() {
        val result = RootRules.classify(0, "0\narm64\n", "", false)
        assertEquals("granted", result["status"])
        assertEquals(0, result["uid"] as Int)
        assertEquals("arm64", result["machine"])
        assertEquals(0, result["exitCode"] as Int)
        assertEquals(RootRules.PROBE_DISPLAY, result["command"])
        assertTrue((result["message"] as String).contains("UID 0"))
    }

    @Test
    fun deniedProbeDoesNotClaimRoot() {
        val result = RootRules.classify(1, "", "Permission denied", false)
        assertEquals("denied", result["status"])
        assertNull(result["uid"])
        assertTrue((result["output"] as String).contains("Permission denied"))
    }

    @Test
    fun timeoutIsUnknownAndNeverGranted() {
        val result = RootRules.classify(null, "0\narm64\n", "", true)
        assertEquals("timeout", result["status"])
        assertTrue((result["message"] as String).contains("结果未知"))
    }

    @Test
    fun nonZeroUidIsNotRoot() {
        val result = RootRules.classify(0, "2000\narm64\n", "", false)
        assertEquals("notRoot", result["status"])
        assertEquals(2000, result["uid"] as Int)
    }

    @Test
    fun unparseableOutputIsError() {
        val result = RootRules.classify(0, "hello\n", "", false)
        assertEquals("error", result["status"])
    }

    @Test
    fun outputIsSanitizedAndTruncated() {
        val raw = "0\narm64\n" + "x".repeat(2000) + "\u001b[31m"
        val result = RootRules.classify(0, raw, "", false)
        val output = result["output"] as String
        assertEquals(RootRules.MAX_OUTPUT_CHARS + 1, output.length)
        assertTrue(output.endsWith("…"))
        assertTrue(!output.contains("\u001b"))
    }

    @Test
    fun unavailableNeverClaimsRoot() {
        val result = RootRules.unavailable("no su")
        assertEquals("unavailable", result["status"])
        assertNull(result["uid"])
        assertEquals(RootRules.PROBE_DISPLAY, result["command"])
    }

    @Test
    fun managerListCoversKnownRootManagers() {
        val packages = RootRules.MANAGERS.map { it.packageName }.toSet()
        assertTrue(packages.contains("me.weishu.kernelsu"))
        assertTrue(packages.contains("com.rifsxd.ksunext"))
        assertTrue(packages.contains("me.bmax.apatch"))
        assertTrue(packages.contains("com.topjohnwu.magisk"))
    }

    @Test
    fun probeCommandIsFixedReadOnly() {
        assertEquals("id -u; uname -m", RootRules.PROBE_COMMAND)
        assertEquals("su -c 'id -u; uname -m'", RootRules.PROBE_DISPLAY)
    }
}
