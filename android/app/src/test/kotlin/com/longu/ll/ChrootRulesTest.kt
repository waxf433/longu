package com.longu.ll

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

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
        assertFalse(wrapper.contains("mount -o bind \"/dev"))
        assertFalse(wrapper.contains("rm -f"))
        assertTrue(wrapper.contains("mount -t tmpfs -o nosuid,noexec,dev,mode=0755,size=1m tmpfs \"\$ROOTFS/dev\""))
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
    fun deviceSetupAvoidsToyboxLoopAndRunsOnce() {
        val (code, trace) = simulateWrapper()
        assertEquals(trace, 0, code)
        assertFalse(trace.contains("losetup"))
        val calls = trace.lines()
        assertEquals(listOf("null c 1 3", "zero c 1 5", "random c 1 8", "urandom c 1 9"),
            calls.filter { it.startsWith("mknod ") }.map { it.substringAfter("mknod -m 666 rootfs/dev/") })
        assertEquals(1, calls.count { it.startsWith("chroot rootfs /usr/bin/setpriv --reuid 10123 --regid 10123 ") })
        assertTrue(trace.indexOf("rootfs/dev/urandom c") < trace.indexOf("chroot rootfs"))
        assertTrue(trace.lastIndexOf("umount rootfs/dev\n") > trace.indexOf("chroot rootfs"))
    }

    @Test
    fun deviceSetupFailuresStopBeforeChrootAndCleanUp() {
        for (stage in listOf("tmpfs", "random")) {
            val (code, trace) = simulateWrapper(stage)
            assertTrue(trace, code != 0)
            assertTrue(trace, trace.contains("chroot 准备失败"))
            assertTrue(trace, trace.contains(if (stage == "tmpfs") "/dev tmpfs" else "/dev/random"))
            assertFalse(trace.contains("chroot rootfs"))
            assertFalse(trace.contains("mount -o bind projects "))
            assertFalse(trace.contains("rootfs/dev/urandom c"))
            if (stage == "tmpfs") assertFalse(trace.contains("mknod -m"))
            val cleanup = trace.substringAfterLast("chroot 准备失败")
            for (dir in listOf("dev", "tmp", "proc")) assertTrue(cleanup.contains("umount rootfs/$dir\n"))
        }
    }

    @Test
    fun missingMknodDoesNotMountAnything() {
        val (code, trace) = simulateWrapper("missing")
        assertTrue(trace, code != 0)
        assertTrue(trace, trace.contains("缺少 mknod"))
        assertFalse(trace.contains("mount -"))
        assertFalse(trace.contains("chroot rootfs"))
    }

    @Test
    fun cleanupDoesNotSwallowOrReplayACommandFailure() {
        val (code, trace) = simulateWrapper("command")
        assertEquals(trace, 42, code)
        assertEquals(1, trace.lines().count { it.startsWith("chroot rootfs ") })
        assertFalse(trace.contains("chroot 准备失败"))
        assertTrue(trace.substringAfter("chroot rootfs ").contains("umount rootfs/dev\n"))
    }

    // Run the generated control flow with no external commands in PATH. Shell
    // functions record requests; no actual mount, device creation or su occurs.
    private fun simulateWrapper(failure: String = ""): Pair<Int, String> {
        assumeTrue(File("/bin/sh").canExecute())
        val dir = Files.createTempDirectory("dragonbone-chroot").toFile()
        val root = File(dir, "rootfs/dev")
        check(root.mkdirs())
        try {
            val mocks = """
                PATH=/nonexistent
                mkdir() { :; }
                umount() { echo "umount ${'$'}*"; }
                mount() {
                  echo "mount ${'$'}*"
                  case "${'$'}*" in
                    *'bind /dev/'*) echo 'mount: losetup failed' >&2; return 1;;
                    *'tmpfs rootfs/dev') if [ '$failure' = tmpfs ]; then return 1; fi;;
                  esac
                  return 0
                }
                mknod() { echo "mknod ${'$'}*"; [ "${'$'}3" != 'rootfs/dev/$failure' ]; }
                if [ '$failure' = missing ]; then unset -f mknod; fi
                chroot() { echo "chroot ${'$'}*"; if [ '$failure' = command ]; then return 42; fi; }
            """.trimIndent()
            val wrapper = ChrootRules.buildWrapper("rootfs", "projects", "ls", ".", 10123, 10123)
            val child = ProcessBuilder("/bin/sh", "-c", "$mocks\n$wrapper").directory(dir).redirectErrorStream(true).start()
            val trace = child.inputStream.bufferedReader().use { it.readText() }
            return child.waitFor() to trace
        } finally {
            dir.deleteRecursively()
        }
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
        assertTrue(wrapper.contains("umount \"\$ROOTFS/dev\""))
        assertTrue(wrapper.contains("umount \"\$ROOTFS/proc\""))
        assertTrue(wrapper.endsWith("true\n"))
        assertFalse(wrapper.contains("chroot"))
    }

    @Test
    fun supportProbeParsesGrantedOutput() {
        val output = "0\naarch64\nCHROOT=/system/bin/chroot\nMOUNT=/system/bin/mount\nUMOUNT=/system/bin/umount\nMKNOD=/system/bin/mknod\n"
        val result = ChrootRules.parseSupport(0, output, "", false)
        assertEquals("granted", result["status"])
        assertEquals(0, result["uid"] as Int)
        assertEquals("aarch64", result["machine"])
        assertEquals("/system/bin/chroot", result["chrootPath"])
        assertEquals("/system/bin/mount", result["mountPath"])
        assertEquals("/system/bin/umount", result["umountPath"])
        assertEquals("/system/bin/mknod", result["mknodPath"])
        assertEquals("su -c '${ChrootRules.SUPPORT_COMMAND}'", ChrootRules.SUPPORT_DISPLAY)
        val noMknod = ChrootRules.parseSupport(0, output.substringBefore("MKNOD="), "", false)
        assertTrue((noMknod["message"] as String).contains("缺少"))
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
