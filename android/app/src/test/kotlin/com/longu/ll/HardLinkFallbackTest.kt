package com.longu.ll

import java.io.ByteArrayOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class HardLinkFallbackTest {
    private val links = HardLinkFallback(eacces = 13, eperm = 1)

    @Test
    fun onlyPermissionDenialsPermitCopy() {
        assertTrue(links.canCopy(13))
        assertTrue(links.canCopy(1))
        // ENOENT, EIO, EEXIST, EXDEV, ENOSPC and ELOOP must propagate.
        for (errno in listOf(2, 5, 17, 18, 28, 40)) assertFalse(links.canCopy(errno))
    }

    @Test
    fun copiesAndRegularFilesShareExtractionLimits() {
        assertThrows(RootfsTar.InvalidArchive::class.java) { links.reserveFile(-1) }
        assertThrows(RootfsTar.InvalidArchive::class.java) { links.reserveFile(RootfsTar.MAX_FILE_BYTES + 1) }
        links.reserveFile(RootfsTar.MAX_FILE_BYTES)
        links.reserveFile(RootfsTar.MAX_TOTAL_BYTES - RootfsTar.MAX_FILE_BYTES)
        assertThrows(RootfsTar.InvalidArchive::class.java) { links.reserveFile(1) }
        repeat(RootfsTar.MAX_ENTRIES - 2) { links.reserveFile(0) }
        assertThrows(RootfsTar.InvalidArchive::class.java) { links.reserveFile(0) }
    }

    @Test
    fun changedLengthFailsAndNeverWritesBeyondReservation() {
        val source = byteArrayOf(1, 2, 3)
        val output = ByteArrayOutputStream()
        assertThrows(IllegalStateException::class.java) { links.copyExact(source.inputStream(), output, 2) }
        assertArrayEquals(byteArrayOf(1, 2), output.toByteArray())
        assertThrows(IllegalStateException::class.java) { links.copyExact(source.inputStream(), output, 4) }
    }

    @Test
    fun binaryContentAndEmptyFilesAreCopiedExactly() {
        for (size in listOf(0, 8192, 16385)) {
            val source = ByteArray(size) { it.toByte() }
            val output = ByteArrayOutputStream()
            links.copyExact(source.inputStream(), output, source.size.toLong())
            assertArrayEquals(source, output.toByteArray())
        }
    }
}
