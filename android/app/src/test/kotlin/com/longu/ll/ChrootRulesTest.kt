package com.longu.ll

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.UUID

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
            "cd '/home/dragon/projects' && exec /bin/sh -c 'echo hi' </dev/null",
            ChrootRules.innerCommand("echo hi", "."),
        )
        assertEquals(
            "cd '/home/dragon/projects/p' && exec /bin/sh -c 'echo '\\''x'\\''' </dev/null",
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
        assertTrue(wrapper.contains(" PATH=/home/dragon/.local/node/bin:/usr/local/sbin:"))
        assertFalse(wrapper.contains("mount -t devpts"))
        assertFalse(wrapper.contains("/usr/bin/script"))
        assertFalse(wrapper.contains(".dragonbone-pty-"))
        assertFalse(wrapper.contains("HISTFILE="))
        assertFalse(ChrootRules.MOUNTS.any { it.contains("devpts") })
        assertFalse(wrapper.contains("busybox"))
        assertTrue(wrapper.contains("trap 'cleanup ||"))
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
    fun onlyTheUnprivilegedShellOpensTheTaskFifoAndExecutesScript() {
        val task = UUID.randomUUID()
        val command = "printf '%s' \"\$(id -u)\"; exit 42"
        val wrapper = ChrootRules.buildWrapper("/r", "/p", command, "it's", 10123, 10456, true, task)
        val input = "'/.dragonbone-pty-$task'"
        val expected = "cd '/home/dragon/projects/it'\\''s' && exec <$input && /usr/bin/unlink $input && " +
            "exec /usr/bin/script -q -e -E never -c ${ChrootRules.quote(command)} /dev/null"
        val launch = wrapper.lines().single { it.startsWith("chroot ") }
        assertTrue(launch.startsWith("chroot \"\$ROOTFS\" /usr/bin/setpriv --reuid 10123 --regid 10456 --clear-groups --no-new-privs /usr/bin/env -i "))
        assertTrue(launch.contains(" PATH=/home/dragon/.local/node/bin:/usr/local/sbin:"))
        assertTrue(launch.contains(" HISTFILE=/dev/null HISTSIZE=0 NODE_REPL_HISTORY= "))
        assertTrue(launch.endsWith(" /bin/sh -c ${ChrootRules.quote(expected)}"))
        assertFalse(wrapper.substringBefore(launch).contains(".dragonbone-pty-"))
        assertFalse(wrapper.contains("--log-in"))
        assertTrue(ChrootRules.INTERACTIVE_MOUNTS.any { it.contains("devpts newinstance") })
        assertTrue(ChrootRules.INTERACTIVE_MOUNTS.any { it.contains("tty") && it.contains("ptmx") })
    }

    @Test
    fun interactiveMountIsPrivateAndTeardownReversesTheNestedMountOrder() {
        val (code, trace) = simulateWrapper(interactive = true)
        assertEquals(trace, 0, code)
        val calls = trace.lines()
        assertEquals(1, calls.count { it.startsWith("mount -t devpts ") })
        assertTrue(calls.contains("mount -t devpts -o newinstance,nosuid,noexec,dev,ptmxmode=0666,mode=0600 devpts rootfs/dev/pts"))
        assertTrue(calls.contains("ln -s pts/ptmx rootfs/dev/ptmx"))
        assertTrue(calls.contains("mknod -m 666 rootfs/dev/tty c 5 0"))
        assertEquals(listOf("mount -o bind projects rootfs/home/dragon/projects"), calls.filter { it.startsWith("mount -o bind ") })
        assertEquals(1, calls.count { it.startsWith("chroot rootfs ") })
        val cleanup = trace.substringAfter("chroot rootfs ")
        assertTrue(cleanup.contains("umount rootfs/dev/pts\n"))
        assertTrue(cleanup.indexOf("umount rootfs/dev/pts\n") < cleanup.indexOf("umount rootfs/dev\n"))
        assertFalse(cleanup.contains("umount rootfs/dev/ptmx"))
    }

    @Test
    fun interactivePreparationNeverFallsBackToAnotherTerminalOrReplays() {
        for (stage in listOf("ptsDir", "devpts", "ptmx", "tty")) {
            val (code, trace) = simulateWrapper(stage, interactive = true)
            assertTrue(trace, code != 0)
            assertTrue(trace, trace.contains("chroot 准备失败"))
            assertFalse(trace.contains("chroot rootfs"))
            assertFalse(trace.contains("mount -o bind "))
            val cleanup = trace.substringAfterLast("chroot 准备失败")
            assertTrue(cleanup.contains("umount rootfs/dev/pts\n"))
            assertTrue(cleanup.contains("umount rootfs/dev\n"))
        }
        val (code, trace) = simulateWrapper("command", interactive = true)
        assertEquals(trace, 42, code)
        assertEquals(1, trace.lines().count { it.startsWith("chroot rootfs ") })
    }

    @Test
    fun privatePtsCleanupRejectsSymlinkAndResidualMountsEvenBeforeANoninteractiveTask() {
        for (manual in listOf(false, true)) {
            val (code, trace) = simulateWrapper("ptsSymlink", cleanupOnly = manual)
            assertTrue(trace, code != 0)
            assertTrue(trace.contains("符号链接"))
            assertFalse(trace.contains("mount "))
            val (busyCode, busyTrace) = simulateWrapper("ptsBusy", cleanupOnly = manual)
            assertTrue(busyTrace, busyCode != 0)
            assertTrue(busyTrace.contains("清理未完成"))
            assertTrue(busyTrace.contains("umount rootfs/dev/pts\n"))
            assertFalse(busyTrace.contains("mount -t "))
            assertFalse(busyTrace.contains("fixture-source"))
        }
        val (code, trace) = simulateWrapper("exitPtyBusy", interactive = true)
        assertEquals(trace, 0, code)
        assertTrue(trace.contains("请检查残留挂载"))
        assertEquals(1, trace.lines().count { it.startsWith("chroot rootfs ") })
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

    @Test
    fun cleanupFailsIfABindRemainsAndNeverStacksAnotherMount() {
        for (manual in listOf(false, true)) {
            val (code, trace) = simulateWrapper("busy", cleanupOnly = manual)
            assertTrue(trace, code != 0)
            assertTrue(trace, trace.contains("清理未完成"))
            assertFalse(trace.contains("mount -"))
            assertFalse(trace.contains("chroot rootfs"))
            assertFalse(trace.contains("fixture-source"))
        }
        assertEquals(0, simulateWrapper(cleanupOnly = true).first)
    }

    @Test
    fun cleanupWarningDoesNotChangeCommandExitOrTriggerReplay() {
        for (exit in listOf(0, 42)) {
            val (code, trace) = simulateWrapper("exitBusy$exit")
            assertEquals(trace, exit, code)
            assertTrue(trace, trace.contains("请检查残留挂载"))
            assertEquals(1, trace.lines().count { it.startsWith("chroot rootfs ") })
        }
    }

    @Test
    fun replacementSymlinkStopsBeforeMountOrUnmount() {
        for (manual in listOf(false, true)) {
            val (code, trace) = simulateWrapper("symlink", cleanupOnly = manual)
            assertTrue(trace, code != 0)
            assertTrue(trace, trace.contains("符号链接"))
            assertFalse(trace.contains("mount "))
            assertFalse(trace.contains("chroot rootfs"))
        }
    }

    // Run the generated control flow with no external commands in PATH. Shell
    // functions record requests; no actual mount, device creation or su occurs.
    private fun simulateWrapper(
        failure: String = "",
        cleanupOnly: Boolean = false,
        interactive: Boolean = false,
    ): Pair<Int, String> {
        assumeTrue(File("/bin/sh").canExecute())
        val dir = Files.createTempDirectory("dragonbone-chroot").toFile()
        val root = File(dir, "rootfs/dev")
        check(root.mkdirs())
        try {
            if (failure == "symlink") Files.createSymbolicLink(File(dir, "rootfs/home").toPath(), root.toPath())
            if (failure == "ptsSymlink") Files.createSymbolicLink(File(root, "pts").toPath(), File(dir, "absent").toPath())
            val point = when (failure) {
                "busy" -> "rootfs/home/dragon/projects"
                "ptsBusy" -> "rootfs/dev/pts"
                else -> "rootfs-other/dev"
            }
            File(dir, "mounts").writeText("fixture-source $point tmpfs rw 0 0\n")
            val mocks = """
                PATH=/nonexistent
                mkdir() { [ "${'$'}1" != 'rootfs/dev/pts' ] || [ '$failure' != ptsDir ]; }
                ln() { echo "ln ${'$'}*"; [ '$failure' != ptmx ]; }
                umount() { echo "umount ${'$'}*"; }
                mount() {
                  echo "mount ${'$'}*"
                  case "${'$'}*" in
                    *'bind /dev/'*) echo 'mount: losetup failed' >&2; return 1;;
                    *'tmpfs rootfs/dev') if [ '$failure' = tmpfs ]; then return 1; fi;;
                    *'devpts rootfs/dev/pts') if [ '$failure' = devpts ]; then return 1; fi;;
                  esac
                  return 0
                }
                mknod() { echo "mknod ${'$'}*"; [ "${'$'}3" != 'rootfs/dev/$failure' ]; }
                if [ '$failure' = missing ]; then unset -f mknod; fi
                chroot() {
                  echo "chroot ${'$'}*"
                  case '$failure' in exitBusy*) echo 'fixture-source rootfs/dev tmpfs rw 0 0' >mounts;; esac
                  case '$failure' in exitPtyBusy) echo 'fixture-source rootfs/dev/pts devpts rw 0 0' >mounts;; esac
                  case '$failure' in command|exitBusy42) return 42;; esac
                  return 0
                }
            """.trimIndent()
            val script = if (cleanupOnly) ChrootRules.cleanupWrapper("rootfs") else
                ChrootRules.buildWrapper("rootfs", "projects", "ls", ".", 10123, 10123, interactive)
            val wrapper = script.replace("/proc/self/mounts", "mounts")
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
        assertTrue(wrapper.endsWith("cleanup\n"))
        assertFalse(wrapper.contains("chroot"))
    }

    @Test
    fun fixedOutputLimitKeepsSupplementaryCharactersWhole() {
        val prefix = "x".repeat(ChrootRules.MAX_OUTPUT_CHARS - 1)
        assertEquals("$prefix…", ChrootRules.truncate("$prefix🐉"))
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
