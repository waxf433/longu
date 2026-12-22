package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.UUID

class PetPackLibraryTest {
    private fun token() = UUID.randomUUID().toString()
    private fun rejected(block: () -> Unit) {
        try { block(); fail("Expected rejected library operation") }
        catch (_: IllegalArgumentException) { }
    }

    @Test fun admitsTwelveAndRejectsThirteenthWithoutChangingSavedEntries() {
        val saved = (0 until 11).associate { token() to 1L }.toMutableMap()
        val last = token()
        PetPackLibrary.admit(saved, last, 1)
        saved[last] = 1
        val before = saved.toMap()
        rejected { PetPackLibrary.admit(saved, token(), 1) }
        assertEquals(before, saved)
        PetPackLibrary.admit(saved, last, 2) // replacement accounting does not add a slot
    }

    @Test fun exactByteLimitsAndOverflowingInputsAreBounded() {
        PetPackLibrary.admit(emptyMap(), token(), PetPackLibrary.MAX_PACK_BYTES)
        for (bytes in listOf(0, -1, PetPackLibrary.MAX_PACK_BYTES + 1, Long.MAX_VALUE)) {
            rejected { PetPackLibrary.admit(emptyMap(), token(), bytes) }
        }
        val saved = (0 until 5).associate { token() to PetPackLibrary.MAX_PACK_BYTES }
        PetPackLibrary.admit(saved, token(), 8L * 1024 * 1024)
        rejected { PetPackLibrary.admit(saved, token(), 8L * 1024 * 1024 + 1) }
        rejected { PetPackLibrary.admit(mapOf(token() to Long.MAX_VALUE), token(), 1) }
    }

    @Test fun activationAndDeletionAcceptOnlyKnownOpaqueTokens() {
        val current = token()
        val other = token()
        val tokens = setOf(current, other)
        assertEquals(other, PetPackLibrary.selected(tokens, other))
        assertEquals(other, PetPackLibrary.removable(tokens, other, current))
        rejected { PetPackLibrary.removable(tokens, current, current) }
        assertEquals(current, PetPackLibrary.removable(tokens, current, null))
        for (invalid in listOf("", "../active", "/tmp/pet", current.uppercase(), token(), "$other/..")) {
            rejected { PetPackLibrary.selected(tokens, invalid) }
            rejected { PetPackLibrary.removable(tokens, invalid, null) }
        }
        assertEquals(setOf(current, other), tokens)
    }

    @Test fun countsOnlyFlatValidatedPrivateFilesAndRejectsLinks() = temporary { root ->
        val dir = PetPackLibrary.directory(root, token()).apply { mkdir() }
        File(dir, "validated.json").writeText("{}")
        File(dir, "frame_0.png").writeBytes(ByteArray(3))
        assertEquals(5L, PetPackLibrary.bytes(dir))
        val outside = File(root, "outside").apply { writeText("private") }
        val link = File(dir, "frame_1.png")
        Files.createSymbolicLink(link.toPath(), outside.toPath())
        rejected { PetPackLibrary.bytes(dir) }
        assertEquals("private", outside.readText())
        assertTrue(link.delete())
        File(dir, "nested").mkdir()
        rejected { PetPackLibrary.bytes(dir) }
    }

    @Test fun rejectsTraversalDirectorySymlinksUnknownFilesAndOversizedPacks() = temporary { root ->
        for (invalid in listOf("..", "../active", "active", "a".repeat(5000))) {
            rejected { PetPackLibrary.directory(root, invalid) }
        }
        val outside = File(root, "outside").apply { mkdir() }
        val linked = File(root, token())
        Files.createSymbolicLink(linked.toPath(), outside.toPath())
        rejected { PetPackLibrary.directory(root, linked.name) }
        val dir = PetPackLibrary.directory(root, token()).apply { mkdir() }
        File(dir, "source.zip").writeText("unverified")
        rejected { PetPackLibrary.bytes(dir) }
        assertTrue(File(dir, "source.zip").delete())
        java.io.RandomAccessFile(File(dir, "frame_0.png"), "rw").use { it.setLength(PetPackLibrary.MAX_PACK_BYTES + 1) }
        rejected { PetPackLibrary.bytes(dir) }
    }

    @Test fun scanningIsBoundedAndNeverIncludesSeparateStagesOrTombstones() = temporary { root ->
        val saved = List(12) { token() }
        saved.forEach { File(root, it).mkdir() }
        File(root, "stages").mkdir()
        File(root, "deleted_${token()}").mkdir()
        File(root, "active").writeText(saved.first())
        assertEquals(saved.sorted(), PetPackLibrary.candidates(root))
        repeat(53) { File(root, token()).mkdir() }
        rejected { PetPackLibrary.candidates(root) }
        assertTrue(File(root, "stages").isDirectory)
    }

    @Test fun rejectsExcessiveFileCounts() = temporary { root ->
        val dir = PetPackLibrary.directory(root, token()).apply { mkdir() }
        repeat(PetPackLibrary.MAX_PACK_FILES + 1) { File(dir, "frame_$it.png").writeText("x") }
        rejected { PetPackLibrary.bytes(dir) }
    }

    @Test fun recoversOnlyDeletionsStillPresentInCommittedIndex() = temporary { root ->
        val interrupted = token()
        val committed = token()
        val interruptedDirectory = File(root, "deleted_$interrupted").apply { mkdir() }
        File(interruptedDirectory, "validated.json").writeText("{}")
        val committedDirectory = File(root, "deleted_$committed").apply { mkdir() }
        File(committedDirectory, "validated.json").writeText("{}")
        PetPackLibrary.recoverDeletions(root, setOf(interrupted))
        assertTrue(File(root, interrupted).isDirectory)
        assertFalse(interruptedDirectory.exists())
        assertFalse(File(root, committed).exists())
        assertTrue(committedDirectory.isDirectory)
        PetPackLibrary.recoverDeletions(root, setOf(interrupted)) // repeat is idempotent
    }

    private fun temporary(block: (File) -> Unit) {
        val root = Files.createTempDirectory("pet-library-test-").toFile().canonicalFile
        try { block(root) } finally {
            // Test-owned directory, no symlink traversal during cleanup.
            Files.walk(root.toPath()).sorted(Comparator.reverseOrder()).forEach { Files.delete(it) }
        }
    }
}
