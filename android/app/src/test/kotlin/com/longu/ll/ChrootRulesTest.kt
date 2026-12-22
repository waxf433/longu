package com.longu.ll

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChrootRulesTest {
    @Test
    fun quoteEscapesSingleQuotes() {
        assertEquals("'plain'", ChrootRules.quote("plain"))
        assertEquals("'a'\\''b'", ChrootRules.quote("a'b"))
    }

    @Test
    fun workdirIsNormalizedAndConfinedToProjectsRoot() {
        assertEquals(".", ChrootRules.normalizeRelativeWorkdir("."))
        assertEquals("proj/sub", ChrootRules.normalizeRelativeWorkdir("./proj//sub"))
        assertEquals("/home/dragon/projects", ChrootRules.absoluteWorkdir("."))
        assertEquals("/home/dragon/projects/proj", ChrootRules.absoluteWorkdir("proj"))
        for (bad in listOf("..", "a/../b", "/etc", "a\u0000b")) {
            try {
                ChrootRules.normalizeRelativeWorkdir(bad)
                throw AssertionError("Expected rejection for $bad")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    @Test
    fun innerCommandQuotesDirectoryAndUserCommand() {
        assertEquals(
            "cd '/home/dragon/projects' && exec /bin/sh -c 'echo hi'",
            ChrootRules.innerCommand("echo hi", "."),
        )
        assertEquals(
            "cd '/home/dragon/projects/p' && exec /bin/sh -c 'echo '\\''x'\\'''",
            ChrootRules.innerCommand("echo 'x'", "p"),
        )
    }

    @Test
    fun wrapperUsesMinimalMountsAndDropsToAppUser() {
        val command = "echo 'hi' && id -u"
        val wrapper = ChrootRules.buildWrapper("/data/app/rootfs", "/data/app/projects", command, "proj", 10123, 10123)
        assertTrue(wrapper.contains("mount -t proc proc \"\$ROOTFS/proc\""))
        assertTrue(wrapper.contains("mount -t tmpfs -o mode=1777,size=64m tmpfs \"\$ROOTFS/tmp\""))
        assertTrue(wrapper.contains("mount -o bind \"/dev/\$d\" \"\$ROOTFS/dev/\$d\""))
        assertTrue(wrapper.contains("mount -o bind \"\$PROJECTS\" \"\$ROOTFS/home/dragon/projects\""))
        assertTrue(wrapper.contains("mkdir -p \"\$PROJECTS\""))
        assertTrue(wrapper.contains("chroot \"\$ROOTFS\" /usr/bin/setpriv --reuid 10123 --regid 10123 --clear-groups --no-new-privs /usr/bin/env -i HOME=/home/dragon "))
        assertFalse(wrapper.contains("busybox"))
        assertTrue(wrapper.contains("trap cleanup EXIT"))
        assertFalse(wrapper.contains("/data/data"))
        assertFalse(wrapper.contains("/storage"))
        val expectedArgument = ChrootRules.quote(
            ChrootRules.innerCommand(command, "proj"),
        )
        assertTrue(wrapper.contains(expectedArgument))
    }

    @Test
    fun commandWithInjectionAttemptStaysInsideQuotedArgument() {
        val command = "echo ok; touch /tmp/escaped; echo \"\$(id -u)\""
        val wrapper = ChrootRules.buildWrapper("/r", "/p", command, ".", 10123, 10123)
        val lines = wrapper.lines().filter { it.isNotBlank() }
        assertTrue(lines.any { it.startsWith("chroot \"\$ROOTFS\" /usr/bin/setpriv --reuid 10123 --regid 10123 --clear-groups --no-new-privs ") })
        val suLine = lines.first { it.startsWith("chroot ") }
        assertTrue(suLine.endsWith(ChrootRules.quote(ChrootRules.innerCommand(command, "."))))
        assertTrue(ChrootRules.innerCommand(command, ".").contains("cd '/home/dragon/projects'"))
    }

    @Test
    fun wrapperRefusesInvalidAppIdentity() {
        for ((uid, gid) in listOf(0 to 10123, 10123 to 0, -1 to 10123)) {
            try {
                ChrootRules.buildWrapper("/r", "/p", "id", ".", uid, gid)
                throw AssertionError("Expected rejection for $uid:$gid")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    @Test
    fun cleanupWrapperOnlyUnmountsKnownPaths() {
        val wrapper = ChrootRules.cleanupWrapper("/r")
        assertTrue(wrapper.contains("umount \"\$ROOTFS/home/dragon/projects\""))
        assertTrue(wrapper.contains("for d in null zero random urandom"))
        assertTrue(wrapper.contains("umount \"\$ROOTFS/proc\""))
        assertTrue(wrapper.endsWith("true\n"))
        assertFalse(wrapper.contains("chroot"))
    }

    @Test
    fun supportProbeParsesGrantedOutput() {
        val output = "0\naarch64\nCHROOT=/system/bin/chroot\nMOUNT=/system/bin/mount\nUMOUNT=/system/bin/umount\n"
        val result = ChrootRules.parseSupport(0, output, "", false)
        assertEquals("granted", result["status"])
        assertEquals(0, result["uid"] as Int)
        assertEquals("aarch64", result["machine"])
        assertEquals("/system/bin/chroot", result["chrootPath"])
        assertEquals("/system/bin/mount", result["mountPath"])
        assertEquals("/system/bin/umount", result["umountPath"])
        assertTrue((result["message"] as String).contains("均可用"))
    }

    @Test
    fun supportProbeReportsDeniedTimeoutAndMissingTools() {
        val denied = ChrootRules.parseSupport(1, "", "Permission denied", false)
        assertEquals("denied", denied["status"])
        assertNull(denied["uid"])

        val timeout = ChrootRules.parseSupport(null, "0\naarch64\n", "", true)
        assertEquals("timeout", timeout["status"])
        assertTrue((timeout["message"] as String).contains("结果未知"))

        val incomplete = ChrootRules.parseSupport(0, "0\naarch64\nCHROOT=/system/bin/chroot\n", "", false)
        assertEquals("granted", incomplete["status"])
        assertTrue((incomplete["message"] as String).contains("缺少"))
    }

    @Test
    fun unavailableSupportNeverClaimsRoot() {
        val result = ChrootRules.supportUnavailable("no su")
        assertEquals("unavailable", result["status"])
        assertNull(result["uid"])
        assertEquals(ChrootRules.SUPPORT_DISPLAY, result["command"])
    }
}
