package com.longu.ll

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class LinuxProcessTest {
    @Test
    fun interactiveWritesExactlyOneUtf8PayloadIncludingLineOrControlKeys() {
        val writes = mutableListOf<String>()
        var releases = 0
        val input = PtyInput("task", { true }, { bytes ->
            writes.add(String(bytes, Charsets.UTF_8))
            bytes.size
        }, { releases++ })
        val requests = listOf("龙🐉\n", "\u0003", "\u0004", "中".repeat(4096))
        for (request in requests) assertTrue(input.write("task", request) { true })
        assertEquals(requests, writes)
        input.close()
        input.close()
        assertEquals(1, releases)
        assertTrue(runCatching { input.write("task", "late") { true } }.isFailure)
        assertEquals(requests, writes)
    }

    @Test
    fun invalidStaleCancelledAndNotYetAttachedInputNeverReachesTheWriter() {
        var ready = false
        var writes = 0
        val input = PtyInput("current", { ready }, { writes++; it.size }, {})
        assertTrue(runCatching { input.write("current", "before-drop") { true } }.isFailure)
        ready = true
        for (invalid in listOf("", "\u0000", "a\u0000b", "x".repeat(4097))) {
            assertFalse(PtyInput.valid(invalid))
            assertTrue(runCatching { input.write("current", invalid) { true } }.isFailure)
        }
        assertTrue(runCatching { input.write("old", "wrong") { true } }.isFailure)
        assertTrue(runCatching { input.write("current", "cancelled") { false } }.isFailure)
        assertEquals(0, writes)
    }

    @Test
    fun shortBrokenOrBlockedWriteFailsWithoutRetryOrInputInError() {
        for (result in listOf(1, 0, -1)) {
            var writes = 0
            val input = PtyInput("task", { true }, { bytes ->
                writes++
                if (result < 0) throw IOException(String(bytes, Charsets.UTF_8))
                result
            }, {})
            val failure = runCatching { input.write("task", "sensitive fixture") { true } }.exceptionOrNull()
            assertTrue(failure is IllegalStateException)
            assertFalse(failure.toString().contains("sensitive fixture"))
            assertEquals(1, writes)
        }
    }

    @Test
    fun eachUtf8EventRoundTripsEvenWhenBytesOrSurrogatesStraddleReads() {
        val text = "a".repeat(4095) + "🐉龙".repeat(2000)
        val fragmented = object : ByteArrayInputStream(text.toByteArray()) {
            override fun read(b: ByteArray, off: Int, len: Int) = super.read(b, off, minOf(1, len))
            override fun available() = 0
        }
        for (input in listOf(text.byteInputStream(), fragmented)) {
            val received = StringBuilder()
            LinuxProcess.readOutput(input, text.length) { received.append(String(it.toByteArray())) }
            assertEquals(text, received.toString())
        }
    }

    @Test
    fun overflowReportsOnceEvenOnLastReadAndDrainsToEof() {
        val marker = "\n[输出过长，已截断]\n"
        for (suffix in listOf("🐉", "🐉".repeat(9000))) {
            val stream = "龙$suffix".byteInputStream()
            val chunks = mutableListOf<String>()
            LinuxProcess.readOutput(stream, 2, chunks::add)
            assertEquals(listOf("龙", marker), chunks)
            assertEquals(0, stream.available())
        }
        val chunks = mutableListOf<String>()
        LinuxProcess.readOutput(("a".repeat(4096) + "b").byteInputStream(), 4096, chunks::add)
        assertEquals(listOf("a".repeat(4096), marker), chunks)
    }

    @Test
    fun noninteractiveInputEndsAndBothUnterminatedTailsArriveBeforeReturn() {
        assumeTrue(File("/bin/sh").canExecute())
        // Only shell builtins: no external commands, privileges or chroot.
        val child = ProcessBuilder("/bin/sh", "-c", "if read -r line; then exit 1; fi; printf 龙; printf 骨 >&2; exit 42")
            .apply { environment()["PATH"] = "/nonexistent" }.start()
        val output = mutableMapOf<String, String>()
        val run = LinuxProcess.run(child, 100, timeoutMs = 3000) { stream, text ->
            output[stream] = output[stream].orEmpty() + text
        }
        assertEquals(42, run.exitCode)
        assertTrue(run.outputComplete)
        assertFalse(run.timedOut)
        assertEquals(mapOf("stdout" to "龙", "stderr" to "骨"), output)
    }

    @Test
    fun alreadyExitedProcessKeepsRealStatusDespiteCancelOrExpiredWait() {
        for (code in listOf(0, 42)) {
            val process = FakeProcess(code)
            val run = LinuxProcess.run(process, 100, cancel = { true }) { _, _ -> }
            assertEquals(code, run.exitCode)
            assertFalse(run.stopRequested)
            assertFalse(process.destroyed)
        }
        val atDeadline = FakeProcess(0)
        val run = LinuxProcess.run(atDeadline, 100, timeoutMs = 1) { _, _ -> }
        assertEquals(0, run.exitCode)
        assertFalse(run.timedOut)
        assertFalse(atDeadline.destroyed)
    }

    @Test
    fun stoppingOnlyTheWrapperDoesNotClaimAnExitCodeOrConfirmedCancellation() {
        for (timeout in listOf(null, 1L)) {
            val process = FakeProcess(null)
            val run = LinuxProcess.run(process, 100, timeout, cancel = { true }) { _, _ -> }
            assertNull(run.exitCode)
            assertTrue(process.destroyed)
            assertEquals(timeout != null, run.timedOut)
            assertEquals(timeout == null, run.stopRequested)
        }
    }

    @Test
    fun shutdownInterruptReleasesProcessAndPreservesInterruptedFlag() {
        val process = FakeProcess(null)
        Thread.currentThread().interrupt()
        try {
            val run = LinuxProcess.run(process, 100, timeoutMs = 100) { _, _ -> }
            assertTrue(Thread.currentThread().isInterrupted)
            assertTrue(process.destroyed)
            assertNull(run.exitCode)
            assertFalse(run.timedOut)
        } finally {
            Thread.interrupted()
        }
    }

    @Test
    fun outputReadFailureIsNotMistakenForEof() {
        val broken = object : InputStream() {
            override fun read(): Int = throw IOException("fixture")
        }
        val run = LinuxProcess.run(FakeProcess(0, broken), 100) { _, _ -> }
        assertEquals(0, run.exitCode)
        assertFalse(run.outputComplete)
    }

    @Test
    fun inheritedPipeGetsClosedAndLateOutputIsNotForwarded() {
        val release = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val pipe = object : ByteArrayInputStream("late".toByteArray()) {
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                release.await(3, TimeUnit.SECONDS)
                return super.read(b, off, len)
            }

            override fun close() {
                if (release.count == 0L) finished.countDown() else release.countDown()
            }
        }
        val chunks = mutableListOf<String>()
        val run = LinuxProcess.run(FakeProcess(0, pipe), 100, drainMs = 10) { _, text -> chunks.add(text) }
        assertFalse(run.outputComplete)
        assertTrue(finished.await(3, TimeUnit.SECONDS))
        assertTrue(chunks.isEmpty())
    }

    private class FakeProcess(private var code: Int?, private val stdout: InputStream = "".byteInputStream()) : Process() {
        var destroyed = false
        override fun getInputStream() = stdout
        override fun getErrorStream() = "".byteInputStream()
        override fun getOutputStream() = ByteArrayOutputStream()
        override fun exitValue() = code ?: throw IllegalThreadStateException()
        override fun waitFor() = exitValue()
        override fun waitFor(timeout: Long, unit: TimeUnit): Boolean {
            if (Thread.interrupted()) throw InterruptedException()
            return false
        }
        override fun destroy() {
            destroyed = true
            code = 143
        }
    }
}
