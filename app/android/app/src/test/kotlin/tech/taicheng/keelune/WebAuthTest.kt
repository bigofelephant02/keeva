package tech.taicheng.keelune

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WebAuthTest {
    @Test
    fun opensHttpsAndReturnsTheUnmodifiedCallbackOnlyOnce() {
        val launched = mutableListOf<String>()
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) {
                launched.add(authUrl)
            }
        })
        val replies = mutableListOf<Result<String>>()
        val authUrl = "https://example.invalid/authorize?state=synthetic&code_challenge=synthetic"
        val callbackUri = "keelune://auth/dropbox?code=synthetic%2Bvalue&state=unverified"

        adapter.open(authUrl, "keelune", replies::add)
        assertEquals(listOf(authUrl), launched)
        adapter.onResume()
        assertTrue("The initial resume must not cancel the newly launched tab", replies.isEmpty())
        adapter.onPause()
        adapter.onNewIntent(callbackUri)
        adapter.onNewIntent(callbackUri)
        adapter.onResume()
        adapter.close()

        assertEquals(1, replies.size)
        assertEquals(callbackUri, replies.single().getOrThrow())
    }

    @Test
    fun rejectsNonHttpsOrInvalidRfc3986CallbackSchemeWithoutLaunching() {
        val launched = mutableListOf<String>()
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) {
                launched.add(authUrl)
            }
        })
        val invalidRequests = listOf(
            "http://example.invalid/authorize" to "keelune",
            "https:///missing-host" to "keelune",
            "https:opaque" to "keelune",
            "https://example.invalid/has space" to "keelune",
            "https://example.invalid/\u0000" to "keelune",
            "https://example.invalid/authorize" to "",
            "https://example.invalid/authorize" to "1scheme",
            "https://example.invalid/authorize" to "bad_scheme",
            "https://example.invalid/authorize" to "bad:scheme",
            "https://example.invalid/authorize" to "bad scheme",
            "https://example.invalid/authorize" to "http",
            "https://example.invalid/authorize" to "https",
            "https://example.invalid/authorize" to "HTTP",
            "https://example.invalid/authorize" to "file",
            "https://example.invalid/authorize" to "data",
            "https://example.invalid/authorize" to "javascript",
            "https://example.invalid/authorize" to "JavaScript",
            "https://example.invalid/authorize" to "js",
            "https://example.invalid/authorize" to "about",
            "https://example.invalid/authorize" to "blob",
        )
        for ((authUrl, scheme) in invalidRequests) {
            val replies = mutableListOf<Result<String>>()
            adapter.open(authUrl, scheme, replies::add)
            assertEquals("Invalid system input must complete once", 1, replies.size)
            assertEquals("failed", (replies.single().exceptionOrNull() as WebAuthException).code)
        }
        assertTrue("Invalid input must never open a system tab", launched.isEmpty())
    }

    @Test
    fun acceptsValidRfc3986SchemesAndMatchesCallbackCaseInsensitively() {
        val launched = mutableListOf<String>()
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) {
                launched.add(authUrl)
            }
        })
        val authUrl = "https://example.invalid/authorize?state=synthetic"
        for ((requestedScheme, callbackUri) in listOf(
            "keelune-test" to "KEELUNE-TEST://callback?code=one",
            "app.auth+v2" to "App.Auth+V2://done?code=two",
        )) {
            val replies = mutableListOf<Result<String>>()
            adapter.open(authUrl, requestedScheme, replies::add)
            adapter.onNewIntent("not-a-uri-without-colon")
            assertTrue(replies.isEmpty())
            adapter.onNewIntent(callbackUri)
            assertEquals(1, replies.size)
            assertEquals(callbackUri, replies.single().getOrThrow())
        }
        assertEquals(2, launched.size)
    }

    @Test
    fun onNewIntentArrivingAfterOnResumeBeforeCancelRunsWinsSafely() {
        val queued = ArrayDeque<Runnable>()
        val adapter = AndroidWebAuth(
            backend = object : CustomTabsBackend {
                override fun launch(authUrl: String) = Unit
            },
            cancelPoster = { runnable -> queued.addLast(runnable) },
        )
        val firstReplies = mutableListOf<Result<String>>()
        val callbackUri = "keelune-test://callback?code=race-win"
        adapter.open("https://example.invalid/authorize", "keelune-test", firstReplies::add)
        adapter.onPause()
        adapter.onResume()
        assertEquals(1, queued.size)

        // Callback arrives on the next looper message before the posted resume-cancel runs.
        adapter.onNewIntent(callbackUri)
        assertEquals(1, firstReplies.size)
        assertEquals(callbackUri, firstReplies.single().getOrThrow())

        // Start a second authorization before the stale resume-cancel task executes.
        val secondReplies = mutableListOf<Result<String>>()
        adapter.open("https://example.invalid/authorize2", "keelune-test", secondReplies::add)
        while (queued.isNotEmpty()) {
            queued.removeFirst().run()
        }
        assertTrue("Stale resume-cancel must not affect completed or new calls", secondReplies.isEmpty())
        assertEquals(1, firstReplies.size)

        // When no callback arrives, flushing the posted resume-cancel cancels the second call once.
        adapter.onPause()
        adapter.onResume()
        while (queued.isNotEmpty()) {
            queued.removeFirst().run()
        }
        assertEquals(1, secondReplies.size)
        assertEquals("cancelled", (secondReplies.single().exceptionOrNull() as WebAuthException).code)
    }

    @Test
    fun failedLaunchReturnsAClassifiedErrorAndDoesNotRetainTheCallback() {
        for (launchError in listOf(WebAuthException("unsupported"), SecurityException())) {
            var launchCount = 0
            val adapter = AndroidWebAuth(object : CustomTabsBackend {
                override fun launch(authUrl: String) {
                    launchCount += 1
                    throw launchError
                }
            })
            val replies = mutableListOf<Result<String>>()
            adapter.open("https://example.invalid/authorize", "keelune", replies::add)
            adapter.onPause()
            adapter.onResume()
            adapter.onNewIntent("keelune://auth/dropbox?code=late-synthetic")
            adapter.close()
            assertEquals("A failed launch must not retry or fall back", 1, launchCount)
            assertEquals("A failed launch must complete once", 1, replies.size)
            val expectedCode = if (launchError is WebAuthException) "unsupported" else "failed"
            assertEquals(expectedCode, (replies.single().exceptionOrNull() as WebAuthException).code)
        }
    }

    @Test
    fun overlappingCallFailsWithoutReplacingThePendingSystemCallback() {
        var launchCount = 0
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) {
                launchCount += 1
            }
        })
        val firstReplies = mutableListOf<Result<String>>()
        val secondReplies = mutableListOf<Result<String>>()
        adapter.open("https://example.invalid/first", "keelune", firstReplies::add)
        adapter.open("https://example.invalid/second", "keelune", secondReplies::add)
        assertEquals("The pending system call must not be replaced", 1, launchCount)
        assertEquals(1, secondReplies.size)
        assertEquals("failed", (secondReplies.single().exceptionOrNull() as WebAuthException).code)
        assertTrue(firstReplies.isEmpty())
        val callbackUri = "keelune://auth/dropbox?code=first-synthetic"
        adapter.onNewIntent(callbackUri)
        adapter.close()
        assertEquals(callbackUri, firstReplies.single().getOrThrow())
        assertEquals(1, secondReplies.size)
    }

    @Test
    fun matchesOnlyTheRequestedSchemeAndLeavesCallbackValidationToRust() {
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) = Unit
        })
        val replies = mutableListOf<Result<String>>()
        adapter.open("https://example.invalid/authorize", "keelune", replies::add)
        adapter.onNewIntent(null)
        adapter.onNewIntent("https://example.invalid/callback?code=synthetic")
        adapter.onNewIntent("other://auth/dropbox?code=synthetic")
        assertTrue("Unrelated intents must not complete the pending call", replies.isEmpty())
        val unvalidatedCallback = "keelune://unverified/route?code=%ZZ&state=unverified"
        adapter.onNewIntent(unvalidatedCallback)
        assertEquals(1, replies.size)
        assertEquals(unvalidatedCallback, replies.single().getOrThrow())
    }

    @Test
    fun returningWithoutCallbackAndDestroyingTheHostCancelPendingCallsOnce() {
        val adapter = AndroidWebAuth(object : CustomTabsBackend {
            override fun launch(authUrl: String) = Unit
        })
        val returnReplies = mutableListOf<Result<String>>()
        adapter.open("https://example.invalid/authorize", "keelune", returnReplies::add)
        adapter.onResume()
        assertTrue("An initial resume is not a return from Custom Tabs", returnReplies.isEmpty())
        adapter.onPause()
        adapter.onResume()
        adapter.onNewIntent("keelune://auth/dropbox?code=late-synthetic")
        adapter.onResume()
        assertEquals(1, returnReplies.size)
        assertEquals("cancelled", (returnReplies.single().exceptionOrNull() as WebAuthException).code)

        val destroyReplies = mutableListOf<Result<String>>()
        adapter.open("https://example.invalid/authorize", "keelune", destroyReplies::add)
        adapter.close()
        adapter.close()
        adapter.onNewIntent("keelune://auth/dropbox?code=late-synthetic")
        adapter.onPause()
        adapter.onResume()
        assertEquals(1, destroyReplies.size)
        assertEquals("cancelled", (destroyReplies.single().exceptionOrNull() as WebAuthException).code)
    }

    @Test
    fun discoversACustomTabsProviderWhenThereIsNoDefaultViewHandler() {
        assertSupportedCandidateLaunches(defaultPackage = null)
    }

    @Test
    fun discoversACustomTabsProviderWhenTheDefaultViewHandlerDoesNotSupportTabs() {
        assertSupportedCandidateLaunches(defaultPackage = "synthetic.view.only")
    }

    @Test
    fun prefersTheSupportedDefaultAndNeverLaunchesWithoutACustomTabsProvider() {
        val authUrl = "https://example.invalid/authorize"
        val supported = FakeCustomTabsSystem("synthetic.tabs", setOf("synthetic.tabs"))
        val supportedAdapter = AndroidWebAuth(AndroidCustomTabsBackend(supported))
        supportedAdapter.open(authUrl, "keelune") { }
        assertEquals(listOf(authUrl to "synthetic.tabs"), supported.launches)
        supportedAdapter.close()

        val unsupported = FakeCustomTabsSystem("synthetic.view.only", emptySet())
        val unsupportedAdapter = AndroidWebAuth(AndroidCustomTabsBackend(unsupported))
        val replies = mutableListOf<Result<String>>()
        unsupportedAdapter.open(authUrl, "keelune", replies::add)
        assertEquals(1, replies.size)
        assertEquals("unsupported", (replies.single().exceptionOrNull() as WebAuthException).code)
        assertTrue("An ordinary VIEW handler is not an authorization fallback", unsupported.launches.isEmpty())
    }

    @Test
    fun rejectsUnregisteredCallbackSchemeAndHardensSingleSettleCancellation() {
        val system = FakeCustomTabsSystem(
            defaultPackage = "synthetic.tabs",
            supportedPackages = setOf("synthetic.tabs"),
            registeredSchemes = setOf("keelune"),
        )
        val adapter = AndroidWebAuth(AndroidCustomTabsBackend(system))

        val mismatchedReplies = mutableListOf<Result<String>>()
        adapter.open("https://example.invalid/authorize", "other-scheme", mismatchedReplies::add)
        assertEquals(1, mismatchedReplies.size)
        assertEquals("failed", (mismatchedReplies.single().exceptionOrNull() as WebAuthException).code)
        assertTrue(system.launches.isEmpty())

        // Duplicate onResume() and reentrant close() inside callback settle strictly once.
        val queued = ArrayDeque<Runnable>()
        val cancelAdapter = AndroidWebAuth(
            backend = AndroidCustomTabsBackend(system),
            cancelPoster = { runnable -> queued.addLast(runnable) },
        )
        val cancelReplies = mutableListOf<Result<String>>()
        cancelAdapter.open("https://example.invalid/authorize", "keelune") { result ->
            cancelReplies.add(result)
            cancelAdapter.close()
        }
        cancelAdapter.onPause()
        cancelAdapter.onResume()
        cancelAdapter.onResume()
        assertEquals("Duplicate onResume must post cancel at most once", 1, queued.size)
        queued.removeFirst().run()
        cancelAdapter.onNewIntent("keelune://auth/dropbox?code=late")
        assertEquals(1, cancelReplies.size)
        assertEquals("cancelled", (cancelReplies.single().exceptionOrNull() as WebAuthException).code)
    }

    private fun assertSupportedCandidateLaunches(defaultPackage: String?) {
        val authUrl = "https://example.invalid/authorize?state=synthetic"
        val system = FakeCustomTabsSystem(defaultPackage, setOf("synthetic.tabs"))
        val adapter = AndroidWebAuth(AndroidCustomTabsBackend(system))
        val replies = mutableListOf<Result<String>>()
        adapter.open(authUrl, "keelune", replies::add)
        assertEquals("An installed Custom Tabs provider must be usable", listOf(authUrl to "synthetic.tabs"), system.launches)
        assertTrue("The supported provider must await its callback", replies.isEmpty())
        val callbackUri = "keelune://auth/dropbox?code=synthetic"
        adapter.onNewIntent(callbackUri)
        assertEquals(callbackUri, replies.single().getOrThrow())
    }

    private class FakeCustomTabsSystem(
        private val defaultPackage: String?,
        private val supportedPackages: Set<String>,
        private val registeredSchemes: Set<String>? = null,
    ) : CustomTabsSystem {
        val launches = mutableListOf<Pair<String, String>>()

        override fun handlesCallbackScheme(callbackScheme: String): Boolean =
            registeredSchemes == null || registeredSchemes.any { it.equals(callbackScheme, ignoreCase = true) }

        override fun candidatePackages(): List<String> = listOf("synthetic.tabs")

        override fun preferredPackage(candidates: List<String>?): String? {
            if (defaultPackage != null && defaultPackage in supportedPackages) return defaultPackage
            return candidates?.firstOrNull { it in supportedPackages }
        }

        override fun launch(authUrl: String, packageName: String) {
            launches.add(authUrl to packageName)
        }
    }
}
