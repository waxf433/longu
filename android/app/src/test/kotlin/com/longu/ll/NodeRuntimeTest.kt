package com.longu.ll

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URL
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.attribute.PosixFilePermissions
import java.security.MessageDigest
import java.util.zip.GZIPOutputStream
import javax.net.ssl.HttpsURLConnection
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Offline synthetic archives only. Nothing from a package is executed. */
class NodeRuntimeTest {
    private val prefix = "node-v24.24.0-linux-arm64"
    private lateinit var temp: Path
    private lateinit var files: File
    private lateinit var home: Path
    private val local get() = home.resolve(".local")
    private val node get() = local.resolve("node")

    @Before
    fun setUp() {
        temp = Files.createTempDirectory("node-runtime-test")
        files = temp.resolve("files").toFile()
        home = Files.createDirectories(files.toPath().resolve("linux/rootfs/home/dragon"))
    }

    @After
    fun tearDown() {
        Files.walk(temp).use { paths -> paths.sorted(Comparator.reverseOrder()).forEach { Files.delete(it) } }
    }

    private data class Entry(val path: String, val kind: Char, val link: String = "", val data: String = "")

    private val valid = listOf(
        Entry(prefix, '5'), Entry("$prefix/bin", '5'),
        Entry("$prefix/bin/node", '0', data = "fake node"),
        Entry("$prefix/bin/npm", '2', "../lib/node_modules/npm/bin/npm-cli.js"),
        Entry("$prefix/bin/npx", '2', "../lib/node_modules/npm/bin/npx-cli.js"),
        Entry("$prefix/bin/corepack", '2', "../lib/node_modules/corepack/dist/corepack.js"),
        Entry("$prefix/lib", '5'), Entry("$prefix/lib/node_modules", '5'),
        Entry("$prefix/lib/node_modules/npm", '5'), Entry("$prefix/lib/node_modules/npm/bin", '5'),
        Entry("$prefix/lib/node_modules/npm/package.json", '0', data = "{}"),
        Entry("$prefix/lib/node_modules/npm/bin/npm-cli.js", '0', data = "fake npm"),
        Entry("$prefix/lib/node_modules/npm/bin/npx-cli.js", '0', data = "fake npx"),
        Entry("$prefix/lib/node_modules/corepack", '5'), Entry("$prefix/lib/node_modules/corepack/dist", '5'),
        Entry("$prefix/lib/node_modules/corepack/dist/corepack.js", '0', data = "fake corepack"),
    )

    private fun archive(entries: List<Entry> = valid): ByteArray {
        val bytes = ByteArrayOutputStream()
        GZIPOutputStream(bytes).use { out ->
            for (entry in entries) {
                val header = ByteArray(512)
                fun put(offset: Int, text: String) = text.toByteArray().copyInto(header, offset)
                put(0, entry.path)
                put(100, "0007777") // must not grant special, group or other bits
                val data = entry.data.toByteArray()
                put(124, data.size.toString(8).padStart(11, '0'))
                put(148, "        ")
                put(156, entry.kind.toString())
                put(157, entry.link)
                put(148, header.sumOf { it.toInt() and 255 }.toString(8).padStart(6, '0') + "\u0000 ")
                out.write(header)
                out.write(data)
                out.write(ByteArray((512 - data.size % 512) % 512))
            }
            out.write(ByteArray(1024))
        }
        return bytes.toByteArray()
    }

    private fun fixture(bytes: ByteArray) = NodeDistribution(
        bytes.size.toLong(),
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it.toInt() and 255) },
        "fake node".length.toLong(),
    )

    private fun assertNoStage() {
        assertEquals(listOf("linux"), files.list()!!.toList())
    }

    @Test
    fun readOnlyStatePinsOfficialReleaseWithoutCreatingAnyFiles() {
        val state = NodeRuntime.state(files)
        assertEquals(false, state["nodeInstalled"])
        assertNull(state["nodeVersion"])
        assertNull(state["nodeBlockedReason"])
        assertEquals("24.24.0", state["nodeRelease"])
        assertEquals("https://nodejs.org/dist/v24.24.0/$prefix.tar.gz", state["nodeUrl"])
        assertEquals(58_151_492L, state["nodeSizeBytes"])
        assertEquals("b6f6681e3560e4d61ffbcd6686e25640624276f4b6b28015647bbeee0fb9a5a8", state["nodeSha256"])
        assertTrue(Files.notExists(local, NOFOLLOW_LINKS))
        assertNoStage()
    }

    @Test
    fun networkPolicyRejectsOtherOriginsRedirectsAndDeclaredSizeMismatchBeforeTheBody() {
        val source = NodeRuntime.state(files)["nodeUrl"] as String
        class Fake(url: String, val status: Int, val length: Long) : HttpsURLConnection(URL(url)) {
            override fun getResponseCode() = status
            override fun getContentLengthLong() = length
            override fun getInputStream() = throw AssertionError("read body")
            override fun getCipherSuite() = error("not connected")
            override fun getLocalCertificates() = error("not connected")
            override fun getServerCertificates() = error("not connected")
            override fun connect() = error("network forbidden")
            override fun disconnect() = Unit
            override fun usingProxy() = false
        }
        val redirect = Fake(source, 302, -1)
        val other = Fake("https://example.org/other", 200, -1)
        for (request in listOf(redirect, other, Fake(source, 200, 10))) {
            assertThrows(IllegalStateException::class.java) { NodeRuntime.openOfficial(request) }
        }
        assertFalse(redirect.instanceFollowRedirects)
        assertFalse(redirect.useCaches)
        assertTrue(redirect.readTimeout > 0 && redirect.connectTimeout > 0)
        assertEquals("identity", redirect.getRequestProperty("Accept-Encoding"))
    }

    @Test
    fun verifiedPackageKeepsExistingLocalDataAndOnlyActivatesOnce() {
        Files.createDirectory(local)
        val other = Files.write(local.resolve("keep"), byteArrayOf(1))
        val bytes = archive()
        val dist = fixture(bytes)
        dist.install(files) { bytes.inputStream() }
        assertEquals(true, dist.state(files)["nodeInstalled"])
        assertEquals("24.24.0", dist.state(files)["nodeVersion"])
        assertEquals(false, NodeRuntime.state(files)["nodeInstalled"]) // different receipt
        assertTrue(Files.isSymbolicLink(node.resolve("bin/npm")))
        assertEquals("fake npm", node.resolve("bin/npm").toFile().readText())
        assertEquals("rwx------", PosixFilePermissions.toString(Files.getPosixFilePermissions(node.resolve("bin/node"))))
        assertThrows(IllegalStateException::class.java) { dist.install(files) { throw AssertionError("downloaded again") } }
        assertEquals("fake node", node.resolve("bin/node").toFile().readText())
        assertEquals(1, Files.size(other))
        Files.write(node.resolve("bin/node"), byteArrayOf(1))
        assertEquals(false, dist.state(files)["nodeInstalled"])
        assertNotNull(dist.state(files)["nodeBlockedReason"])
        assertNoStage()
    }

    @Test
    fun createsLocalOnlyOnSuccessAndWillNotFollowReplacedEntrypoint() {
        val bytes = archive()
        val dist = fixture(bytes)
        dist.install(files) { bytes.inputStream() }
        assertEquals(true, dist.state(files)["nodeInstalled"])
        val moved = Files.move(node.resolve("bin"), temp.resolve("external-bin"))
        Files.createSymbolicLink(node.resolve("bin"), moved)
        assertEquals(false, dist.state(files)["nodeInstalled"])
        assertNotNull(dist.state(files)["nodeBlockedReason"])
        assertNoStage()
    }

    @Test
    fun mismatchedSizeHashOrGzipTrailerLeavesHomeUntouched() {
        val bytes = archive()
        val dist = fixture(bytes)
        for (bad in listOf(bytes.copyOf(bytes.size - 1), bytes + ByteArray(4096), ByteArray(bytes.size))) {
            val stream = bad.inputStream()
            val error = assertThrows(IllegalStateException::class.java) { dist.install(files) { stream } }
            if (bad.size == bytes.size) assertTrue(error.message!!.contains("SHA-256"))
            if (bad.size > bytes.size) assertEquals(4095, stream.available())
            assertTrue(Files.notExists(local, NOFOLLOW_LINKS))
            assertNoStage()
        }
        bytes[bytes.size - 8] = (bytes[bytes.size - 8].toInt() xor 1).toByte()
        assertThrows(java.io.IOException::class.java) { fixture(bytes).install(files) { bytes.inputStream() } }
        assertTrue(Files.notExists(local, NOFOLLOW_LINKS))
        assertNoStage()
    }

    @Test
    fun unsafeArchivesCannotTraverseOrPublishEvenWithMatchingChecksum() {
        val outside = temp.resolve("outside")
        val malicious = listOf(
            Entry("$prefix/../../../../outside", '0', data = "overwrite"),
            Entry(outside.toString(), '0', data = "overwrite"),
            Entry("other/file", '0'), Entry("$prefix/bin/npm/evil", '0'),
            Entry("$prefix/evil", '2', outside.toString()),
            Entry("$prefix/copy", '1', "$prefix/bin/node"),
            Entry("$prefix/bin/node", '0', data = "overwrite"),
        )
        val changedLink = valid.map { if (it.path == "$prefix/bin/npm") it.copy(link = "../../../../outside") else it }
        for (entries in malicious.map { valid + it } + listOf(changedLink, valid.filterNot { it.path.endsWith("/bin/node") })) {
            val bytes = archive(entries)
            assertThrows(Exception::class.java) { fixture(bytes).install(files) { bytes.inputStream() } }
            assertTrue(Files.notExists(outside, NOFOLLOW_LINKS))
            assertTrue(Files.notExists(local, NOFOLLOW_LINKS))
            assertNoStage()
        }
    }

    @Test
    fun preexistingDirectoryOrBrokenLinkNeverOpensDownload() {
        val dist = fixture(archive())
        fun blocked() {
            assertNotNull(dist.state(files)["nodeBlockedReason"])
            assertThrows(IllegalStateException::class.java) { dist.install(files) { throw AssertionError("downloaded") } }
            assertNoStage()
        }
        Files.createDirectories(node)
        blocked()
        assertTrue(Files.isDirectory(node, NOFOLLOW_LINKS))
        Files.delete(node)
        Files.createSymbolicLink(node, temp.resolve("missing"))
        blocked()
        assertTrue(Files.isSymbolicLink(node))
        Files.delete(node)
        Files.delete(local)
        Files.createSymbolicLink(local, temp)
        blocked()
        assertTrue(Files.isSymbolicLink(local))
        assertTrue(Files.notExists(temp.resolve("node"), NOFOLLOW_LINKS))
    }

    @Test
    fun rechecksDestinationAfterDownloadAndDoesNotReplaceAnEmptyDirectory() {
        val bytes = archive()
        Files.createDirectory(local)
        assertThrows(IllegalStateException::class.java) {
            fixture(bytes).install(files) {
                Files.createDirectory(node)
                bytes.inputStream()
            }
        }
        assertTrue(node.toFile().list()!!.isEmpty())
        assertNoStage()
    }

    @Test
    fun insufficientSpaceFailsBeforeOpeningDownload() {
        val limited = object : File(files.absolutePath) {
            override fun getUsableSpace() = 10L
        }
        val error = assertThrows(IllegalStateException::class.java) {
            fixture(archive()).install(limited) { throw AssertionError("downloaded") }
        }
        assertTrue(error.message!!.contains("存储空间"))
        assertNoStage()
    }

    @Test
    fun interruptedDownloadDoesNotCommitOrRetry() {
        val bytes = archive()
        var attempts = 0
        try {
            assertThrows(java.io.IOException::class.java) {
                fixture(bytes).install(files) {
                    attempts++
                    object : ByteArrayInputStream(bytes) {
                        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                            Thread.currentThread().interrupt()
                            return super.read(buffer, offset, length)
                        }
                    }
                }
            }
            assertTrue(Thread.currentThread().isInterrupted)
        } finally {
            Thread.interrupted()
        }
        assertEquals(1, attempts)
        assertTrue(Files.notExists(local, NOFOLLOW_LINKS))
        assertNoStage()
    }
}
