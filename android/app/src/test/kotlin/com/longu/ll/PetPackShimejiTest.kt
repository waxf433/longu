package com.longu.ll

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class PetPackShimejiTest {
    private val images = (1..3).associate { "img/shime$it.png" to byteArrayOf(it.toByte()) }
    private fun fixture() = requireNotNull(javaClass.getResourceAsStream("/shimeji/actions.xml")).use { it.readBytes() }
    private fun parse(xml: String, behaviors: String? = null) = PetPackShimeji.parse(
        PetPackArchive.Contents(xml.toByteArray(), images, "shimeji", "Test", behaviors?.toByteArray()))
    private fun document(body: String) = "<Shimeji><ActionList>$body</ActionList></Shimeji>"
    private fun action(name: String = "Stand", body: String = "<Animation><Pose Image='/shime1.png' Duration='6'/></Animation>") =
        "<Action Name='$name'>$body</Action>"

    @Test fun realStructureFixturePreservesPoseOrderTickTimingAndNestedStaticReferences() {
        val result = PetPackShimeji.parse(PetPackArchive.Contents(fixture(), images, "shimeji"))
        assertEquals(setOf("idle", "walk", "jump", "fall", "climb", "drag", "play"), result.animations.keys)
        assertEquals(listOf(100, 200), result.animations.getValue("idle").map { it.durationMs })
        assertEquals(listOf("img/shime1.png", "img/shime2.png", "img/shime3.png", "img/shime1.png", "img/shime3.png", "img/shime1.png"),
            result.animations.getValue("walk").map { it.path })
        assertEquals(listOf(100, 200, 17, 50, 17, 50), result.animations.getValue("walk").map { it.durationMs })
        assertEquals(33, result.animations.getValue("fall").single().durationMs)
        assertEquals(7, result.animations.getValue("play").size)
        assertEquals(PetFrameLayout.Anchor(64, 128), result.animations.getValue("idle").first().anchor)
        assertNull(result.animations.getValue("fall").single().anchor)
        assertTrue(result.warnings.any { it.contains("Embedded") && it.contains("不加载 Class") })
    }

    @Test fun rootAndSingleFolderZipUseTheSameImageReferences() {
        for (prefix in listOf("", "My Dragon/")) archive(
            prefix + "conf/actions.xml" to fixture(),
            prefix + "conf/behaviors.xml" to "<Shimeji><BehaviorList/></Shimeji>".toByteArray(),
            prefix + "README.txt" to "Original fixture".toByteArray(),
            *(images.map { prefix + it.key to it.value }.toTypedArray())
        ) { file ->
            val contents = PetPackArchive.scan(file)
            assertEquals("shimeji", contents.format)
            assertEquals(if (prefix.isBlank()) "Shimeji" else "My Dragon", contents.sourceName)
            assertEquals(images.keys, contents.images.keys)
            assertEquals(6, PetPackShimeji.parse(contents).animations.getValue("walk").size)
            assertTrue(PetPackShimeji.parse(contents).warnings.any { it.contains("behaviors.xml") })
        }
    }

    @Test fun staticAnchorsPreserveNegativeCoordinatesAndReferences() {
        val result = parse(document(action(body = "<Animation><Pose Image='/shime1.png' ImageAnchor=' -12, 140 ' Duration='6'/></Animation>") +
            action("Walk", "<ActionReference Name='Stand'/>")))
        assertEquals(PetFrameLayout.Anchor(-12, 140), result.animations.getValue("idle").single().anchor)
        assertEquals(result.animations.getValue("idle"), result.animations.getValue("walk"))
    }

    @Test fun dynamicAnchorIsSkippedAndMalformedStaticAnchorsAreRejected() {
        val result = parse(document(action(body = "<Animation><Pose Image='/missing.png' ImageAnchor='#{x},0' Duration='0'/>" +
            "<Pose Image='/shime2.png' Duration='6'/></Animation>")))
        assertEquals("img/shime2.png", result.animations.getValue("idle").single().path)
        assertTrue(result.warnings.any { it.contains("动态 ImageAnchor") })
        for (anchor in listOf("", "1", "1,2,3", "1.5,2", "32769,0", "-32769,0", "0,2147483648")) rejected {
            parse(document(action(body = "<Animation><Pose Image='/shime1.png' ImageAnchor='$anchor' Duration='6'/></Animation>")))
        }
    }

    @Test fun staticImageRightIsImportedAndLookRightDoesNotChangeIt() {
        val result = parse(document(action(body = "<Animation><Pose Image='/shime1.png' ImageRight='/shime2.png' " +
            "ImageAnchor='12,30' LookRight='true' Duration='6'/></Animation>")))
        val frame = result.animations.getValue("idle").single()
        assertEquals("img/shime1.png", frame.path)
        assertEquals("img/shime2.png", frame.rightPath)
        assertEquals(PetFrameLayout.Anchor(12, 30), frame.anchor)
        assertTrue(result.warnings.any { it.contains("朝向由龙骨控制") })
        assertFalse(result.warnings.any { it.contains("ImageRight") })
        val referenced = parse(document(action(body = "<Animation><Pose Image='img/shime1.png' ImageRight='img/shime2.png' Duration='6'/></Animation>") +
            action("Walk", "<ActionReference Name='Stand'/>")))
        assertEquals(referenced.animations.getValue("idle"), referenced.animations.getValue("walk"))
        assertNull(referenced.animations.getValue("idle").single().anchor)
    }

    @Test fun dynamicImageRightSkipsPoseBeforeValidatingAnyStaticPoseFields() {
        for (expression in listOf("#{rightImage}", "\u0024{rightImage}")) {
            val result = parse(document(action(body = "<Animation>" +
                "<Pose Image='../invalid.jpg' ImageRight='$expression' ImageAnchor='bad' Duration='0'/>" +
                "<Pose Image='/missing.png' ImageRight='$expression' Duration='6'/>" +
                "<Pose ImageRight='$expression'/>" +
                "<Pose Image='/shime2.png' Duration='6'/></Animation>")))
            assertEquals(listOf("img/shime2.png"), result.animations.getValue("idle").map { it.path })
            assertTrue(result.warnings.any { it.contains("动态 ImageRight") && it.contains("不求值") })
        }
    }

    @Test fun staticImageRightUsesPngPathRulesAndMustExist() {
        for (right in listOf("", "../shime2.png", "/../shime2.png", "//shime2.png", "C:/shime2.png",
            "foo\\shime2.png", "./shime2.png", "shime2.jpg", "/missing.png")) rejected {
            parse(document(action(body = "<Animation><Pose Image='/shime1.png' ImageRight='$right' Duration='6'/></Animation>")))
        }
        // ImageRight presence does not make malformed static anchors or durations acceptable.
        rejected { parse(document(action(body = "<Animation><Pose Image='/shime1.png' ImageRight='/shime2.png' ImageAnchor='32769,0' Duration='6'/></Animation>"))) }
        rejected { parse(document(action(body = "<Animation><Pose Image='/shime1.png' ImageRight='/shime2.png' Duration='0'/></Animation>"))) }
    }

    @Test fun conditionsAndExpressionsAreSkippedAndWarnedWithoutEvaluation() {
        val xml = document(action(body = "<Animation Condition='#{true}'><Pose Image='/missing.png' Duration='1'/></Animation>" +
            "<Animation><Pose Image='/shime1.png' Duration='\u0024{runtime.exec()}'/><Pose Image='/shime2.png' Duration='12'/></Animation>") +
            "<Action Name='Danger' Condition='#{true}'><ActionReference Name='missing'/></Action>")
        val result = parse(xml)
        assertEquals(listOf("img/shime2.png"), result.animations.getValue("idle").map { it.path })
        assertTrue(result.warnings.any { it.contains("Condition") })
        assertTrue(result.warnings.any { it.contains("表达式") })
    }

    @Test fun selectsFirstStaticAnimationAndDoesNotPretendSelectIsSequence() {
        val result = parse(document(action(body = "<Animation><Pose Image='/shime1.png' Duration='6'/></Animation>" +
            "<Animation><Pose Image='/shime2.png' Duration='6'/></Animation>") +
            "<Action Name='Walk' Type='Select'><ActionReference Name='Stand'/></Action>"))
        assertEquals(1, result.animations.getValue("idle").size)
        assertFalse(result.animations.containsKey("walk"))
        assertTrue(result.warnings.any { it.contains("Select") })
    }

    @Test fun embeddedImportsOnlyVisualPosesAndNeverResolvesItsBehaviorReferences() {
        val result = parse(document(action() + "<Action Name='Fall' Type='Embedded' Class='java.lang.Runtime'>" +
            "<ActionReference Name='missing'/><Animation><Pose Image='/shime2.png' Duration='6'/></Animation></Action>"))
        assertEquals("img/shime2.png", result.animations.getValue("fall").single().path)
        assertTrue(result.warnings.any { it.contains("Embedded") && it.contains("ActionReference") })
    }

    @Test fun clockPlaysImportedTimelineAtConvertedDurationsAndCanSelectClimb() {
        val result = PetPackShimeji.parse(PetPackArchive.Contents(fixture(), images, "shimeji"))
        val clock = PetAnimationClock()
        clock.load(result.animations.mapValues { it.value.map { frame -> frame.durationMs } }, 0)
        assertFalse(clock.tick(99))
        assertTrue(clock.tick(100)); assertEquals(1, clock.index)
        assertFalse(clock.tick(299))
        assertTrue(clock.tick(300)); assertEquals(0, clock.index)
        assertTrue(clock.select("climb", 400)); assertEquals("climb", clock.action)
        assertEquals(133L, clock.delay(400))
    }

    @Test fun rejectsDtdEntityExternalReferencesAndMalformedXml() {
        val safe = document(action())
        listOf("<!DOCTYPE Shimeji SYSTEM 'file:///etc/passwd'>$safe",
            "<!DOCTYPE Shimeji [<!ENTITY x SYSTEM 'https://invalid.example/x'>]>$safe",
            "<!DOCTYPE Shimeji [<!ENTITY a '123'><!ENTITY b '&a;&a;'>]>$safe",
            "<?probe execute?>$safe", "<Shimeji>", safe.replace("Duration='6'", "Duration='6'>&xx;</Pose"),
            safe.replace("<ActionList>", "<ActionList>\u0000")).forEach { bad -> rejected { parse(bad) } }
        rejected { parse(safe, "<!DOCTYPE Shimeji SYSTEM 'https://invalid.example/x'><Shimeji/>") }
        rejected { PetPackShimeji.parse(PetPackArchive.Contents("<Shimeji/>".toByteArray(Charsets.UTF_16), images, "shimeji")) }
    }

    @Test fun rejectsReferenceCyclesMissingReferencesAndExponentialExpansion() {
        rejected { parse(document(action(body = "<ActionReference Name='Stand'/>"))) }
        rejected { parse(document(action(body = "<ActionReference Name='Other'/>") + action("Other", "<ActionReference Name='Stand'/>"))) }
        rejected { parse(document(action(body = "<ActionReference Name='missing'/>"))) }
        val chain = (0..9).joinToString("") { index ->
            action(if (index == 0) "Stand" else "A$index", if (index == 9) "<Animation><Pose Image='/shime1.png' Duration='1'/></Animation>"
                else "<ActionReference Name='A${index + 1}'/><ActionReference Name='A${index + 1}'/>")
        }
        rejected { parse(document(chain)) }
    }

    @Test fun rejectsUnsafePathsMissingImagesAndInvalidDurations() {
        listOf("../shime1.png", "/../shime1.png", "//shime1.png", "C:/shime1.png", "foo\\shime1.png", "./shime1.png", "shime1.jpg").forEach {
            rejected { PetPackShimeji.imagePath(it) }
        }
        rejected { parse(document(action(body = "<Animation><Pose Image='/missing.png' Duration='6'/></Animation>"))) }
        for (duration in listOf("0", "-1", "3601")) rejected {
            parse(document(action(body = "<Animation><Pose Image='/shime1.png' Duration='$duration'/></Animation>")))
        }
    }

    @Test fun refusesEmptyStaticSubsetAndFallsBackForUnmappedStaticActionName() {
        rejected { parse(document("<Action Name='Stand' Condition='true'><Animation><Pose Image='/shime1.png' Duration='6'/></Animation></Action>")) }
        val result = parse(document(action("CustomName")))
        assertEquals(100, result.animations.getValue("idle").single().durationMs)
        assertTrue(result.warnings.any { it.contains("CustomName") })
    }

    @Test fun boundsXmlDepthNodeCountByteSizeAndCancellation() {
        rejected { parse("<Shimeji>" + "<X>".repeat(40) + "</X>".repeat(40) + "</Shimeji>") }
        rejected { parse(document(action() + "<X/>".repeat(4096))) }
        rejected { parse(" ".repeat(PetPackRules.MAX_MANIFEST_BYTES + 1)) }
        Thread.currentThread().interrupt()
        try {
            try { parse(document(action())); fail("Cancellation ignored") } catch (_: java.io.InterruptedIOException) { }
        } finally { Thread.interrupted() }
    }

    @Test fun zipRejectsAmbiguousRootsRuntimeFilesAndTraversal() {
        listOf("two/conf/actions.xml", "a/b/conf/actions.xml", "runtime.jar", "conf/evil.xml", "../escape.png", "img/shime1.png.exe").forEach { extra ->
            archive("conf/actions.xml" to fixture(), extra to byteArrayOf(1)) { rejected { PetPackArchive.scan(it) } }
        }
        archive("pet.json" to "{}".toByteArray(), "conf/actions.xml" to fixture()) { rejected { PetPackArchive.scan(it) } }
        archive("Pack/conf/actions.xml" to fixture(), "img/shime1.png" to byteArrayOf(1)) { rejected { PetPackArchive.scan(it) } }
    }

    @Test fun shimejiSupportsMoreThan64ImagesButEnforcesItsOwnLimit() {
        for (size in listOf(256, 257)) {
            archive("conf/actions.xml" to fixture(), *((1..size).map { "img/shime$it.png" to byteArrayOf(1) }.toTypedArray())) { file ->
                if (size == 256) assertEquals(256, PetPackArchive.scan(file).images.size) else rejected { PetPackArchive.scan(file) }
            }
        }
    }

    @Test fun verifiesExternalOriginalSampleWhenProvidedToJvmRunner() {
        val path = System.getProperty("pet.shimeji.sample")
        org.junit.Assume.assumeTrue("Pass a sample ZIP to run-pet-pack-tests.sh for this integration check", !path.isNullOrBlank())
        val contents = PetPackArchive.scan(File(requireNotNull(path)))
        assertEquals("shimeji", contents.format)
        val parsed = PetPackShimeji.parse(contents)
        assertEquals(setOf("idle", "walk", "jump", "fall", "climb", "drag", "play"), parsed.animations.keys)
        assertTrue(parsed.animations.values.all { it.isNotEmpty() })
        val directional = parsed.animations.values.flatten().any { it.rightPath != null }
        for (frames in parsed.animations.values) for (frame in frames) {
            for (image in listOfNotNull(frame.path, frame.rightPath)) {
                val bytes = contents.images.getValue(image)
                assertTrue(bytes.size > 8)
                assertArrayEquals(byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10), bytes.copyOfRange(0, 8))
            }
            if (directional) {
                assertNotNull("Directional sample must provide ImageRight for every pose", frame.rightPath)
                val rightBytes = contents.images.getValue(requireNotNull(frame.rightPath))
                assertFalse("Directional sample must use distinct left/right images",
                    contents.images.getValue(frame.path).contentEquals(rightBytes))
            }
        }
    }

    private fun archive(vararg entries: Pair<String, ByteArray>, block: (File) -> Unit) {
        val directory = Files.createTempDirectory("shimeji-test").toFile()
        val file = File(directory, "source.zip")
        try {
            ZipOutputStream(file.outputStream()).use { zip -> entries.forEach { (name, bytes) ->
                zip.putNextEntry(ZipEntry(name)); zip.write(bytes); zip.closeEntry()
            } }
            block(file)
        } finally { file.delete(); directory.delete() }
    }
    private fun rejected(block: () -> Unit) {
        try { block(); fail("Unsafe or unsupported input accepted") } catch (_: IllegalArgumentException) { }
    }
}
