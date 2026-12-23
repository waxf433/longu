package com.longu.ll

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HarnessDestinationsTest {
    @Test fun fixedPagesIgnoreUntrustedArguments() {
        for (page in listOf("plugins", "remote", "engine")) {
            assertEquals("dshgo://open/$page", HarnessDestinations.resolve(page, "extra"))
        }
        assertNull(HarnessDestinations.resolve("install", null))
    }

    @Test fun onlyBareOriginsReachTheBrowser() {
        for (url in listOf("http://127.0.0.1:3080", "https://host.example", "https://host.example:8443")) {
            assertEquals("$url/", HarnessDestinations.resolve("web", url))
            assertEquals("$url/", HarnessDestinations.resolve("web", "$url/"))
        }
        for (url in listOf(null, "http://host.example", "http://127.0.0.1.example", "file:///tmp",
            "https://a@host.example", "https://host.example/#x", "https://host.example?x",
            "https://host.example:65536", "https://host.example/..", "https://host.example\\@a")) {
            assertNull(HarnessDestinations.resolve("web", url))
        }
    }
}
