package tech.taicheng.keelune

import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.UserNotAuthenticatedException
import android.system.ErrnoException
import android.system.OsConstants
import androidx.biometric.BiometricPrompt
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.security.GeneralSecurityException
import java.security.InvalidAlgorithmParameterException
import java.security.Key
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStoreException
import java.security.PrivateKey
import java.security.ProviderException
import java.security.PublicKey
import java.security.UnrecoverableKeyException
import java.security.cert.Certificate
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class SecureStoreTest {
    private lateinit var tempRoot: File
    private lateinit var keyBackend: FakeKeyBackend
    private lateinit var biometric: FakeBiometricAuthenticator
    private lateinit var dispatchedCount: MutableList<String>
    private lateinit var store: AndroidSecureStore

    @Before
    fun setUp() {
        tempRoot = Files.createTempDirectory("keelune-secure-store-test").toFile()
        keyBackend = FakeKeyBackend()
        biometric = FakeBiometricAuthenticator()
        dispatchedCount = mutableListOf()
        store = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { runnable -> runnable.run() },
            mainDispatcher = { block ->
                dispatchedCount.add("main")
                block()
            },
        )
    }

    @After
    fun tearDown() {
        tempRoot.deleteRecursively()
    }

    @Test
    fun putWithBiometryCurrentSetPromptsWithCryptoObjectAndZeroizesInput() {
        val secret = "synthetic-secret-bytes".encodeToByteArray()
        val originalCopy = secret.copyOf()

        var putResult: Result<Unit>? = null
        store.put("acct-1", secret, "biometryCurrentSet", "Enroll Fingerprint") { putResult = it }

        assertTrue(putResult!!.isSuccess)
        assertEquals(1, biometric.authCallCount)
        assertEquals("Enroll Fingerprint", biometric.lastPrompt)
        assertEquals("Synthetic Cancel", biometric.lastNegativeButtonText)
        assertTrue(biometric.lastCipher != null)
        assertTrue(secret.all { it == 0.toByte() })

        val storeDir = File(tempRoot, "secure_store")
        assertTrue(storeDir.isDirectory)
        assertEquals(1, storeDir.listFiles()?.size)
        assertFalse(originalCopy.contentEquals(secret))

        var readResult: Result<ByteArray>? = null
        store.get("acct-1", "Verify") { readResult = it }
        assertArrayEquals(originalCopy, requireNotNull(readResult).getOrThrow())
    }

    @Test
    fun putWithBiometryCurrentSetAndBlankPromptFailsUnavailableWithoutWritingAndZeroizesInput() {
        for (blankPrompt in listOf("", "  \t\n  ")) {
            val secret = "blank-prompt-secret".encodeToByteArray()
            var putResult: Result<Unit>? = null
            store.put("acct-blank", secret, "biometryCurrentSet", blankPrompt) { putResult = it }

            val err = requireNotNull(putResult).exceptionOrNull() as SecureStoreException
            assertEquals("unavailable", err.code)
            assertEquals(0, biometric.authCallCount)
            assertEquals(0, keyBackend.rsaDecryptInitCalls)
            assertTrue(secret.all { it == 0.toByte() })
        }
        var listResult: Result<List<String>>? = null
        store.list { listResult = it }
        assertEquals(emptyList<String>(), requireNotNull(listResult).getOrThrow())

        // Existing envelope must not be overwritten when blank prompt is rejected.
        val existing = "existing-bio-secret".encodeToByteArray()
        store.put("acct-blank-keep", existing.copyOf(), "biometryCurrentSet", "Enroll") {}
        val authCallsAfterSeed = biometric.authCallCount
        val replacement = "should-not-overwrite".encodeToByteArray()
        var rejectResult: Result<Unit>? = null
        store.put("acct-blank-keep", replacement, "biometryCurrentSet", "   ") { rejectResult = it }
        assertEquals("unavailable", (requireNotNull(rejectResult).exceptionOrNull() as SecureStoreException).code)
        assertEquals(authCallsAfterSeed, biometric.authCallCount)
        assertTrue(replacement.all { it == 0.toByte() })

        var readBack: Result<ByteArray>? = null
        store.get("acct-blank-keep", "Verify") { readBack = it }
        assertArrayEquals(existing, requireNotNull(readBack).getOrThrow())

        // Blank negative button text fails without prompting or writing and wipes bytes.
        val blankNegativeStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "  ",
            workerExecutor = Executor { it.run() },
            mainDispatcher = { it() },
        )
        val negBytes = "blank-neg-secret".encodeToByteArray()
        var negResult: Result<Unit>? = null
        blankNegativeStore.put("acct-blank-neg", negBytes, "biometryCurrentSet", "Enroll") { negResult = it }
        assertEquals("failed", (requireNotNull(negResult).exceptionOrNull() as SecureStoreException).code)
        assertTrue(negBytes.all { it == 0.toByte() })
    }

    @Test
    fun putWithBiometryCurrentSetUserCancelOrFailureDoesNotWriteOrOverwriteAndZeroizesInput() {
        val cancelSysErr = AndroidBiometricAuthenticator.biometricSystemError(BiometricPrompt.ERROR_USER_CANCELED)
        biometric.enqueueFailure("cancelled", cancelSysErr)
        val freshSecret = "fresh-cancel-secret".encodeToByteArray()
        var freshPut: Result<Unit>? = null
        store.put("acct-cancel-fresh", freshSecret, "biometryCurrentSet", "Enroll") { freshPut = it }
        val freshErr = requireNotNull(freshPut).exceptionOrNull() as SecureStoreException
        assertEquals("cancelled", freshErr.code)
        assertEquals(cancelSysErr, freshErr.systemError)
        assertTrue(freshSecret.all { it == 0.toByte() })

        var listAfterCancel: Result<List<String>>? = null
        store.list { listAfterCancel = it }
        assertEquals(emptyList<String>(), requireNotNull(listAfterCancel).getOrThrow())
        var missingGet: Result<ByteArray>? = null
        store.get("acct-cancel-fresh", "Verify") { missingGet = it }
        assertEquals("notFound", (requireNotNull(missingGet).exceptionOrNull() as SecureStoreException).code)

        // Existing biometric envelope must remain untouched on user cancel / failure.
        val initialBio = "initial-bio".encodeToByteArray()
        store.put("acct-cancel-bio", initialBio.copyOf(), "biometryCurrentSet", "Enroll") {}
        for (code in listOf("cancelled", "unavailable", "failed")) {
            biometric.enqueueFailure(code)
            val attempt = "overwrite-$code".encodeToByteArray()
            var overwriteRes: Result<Unit>? = null
            store.put("acct-cancel-bio", attempt, "biometryCurrentSet", "Re-enroll") { overwriteRes = it }
            assertEquals(code, (requireNotNull(overwriteRes).exceptionOrNull() as SecureStoreException).code)
            assertTrue(attempt.all { it == 0.toByte() })
        }
        var readBio: Result<ByteArray>? = null
        store.get("acct-cancel-bio", "Verify") { readBio = it }
        assertArrayEquals(initialBio, requireNotNull(readBio).getOrThrow())

        // Existing device-bound envelope and device key must remain intact on biometric cancel.
        val initialDev = "initial-dev".encodeToByteArray()
        store.put("acct-cancel-dev", initialDev.copyOf(), "whenUnlockedThisDeviceOnly", "") {}
        val deletedCountBeforeUpgrade = keyBackend.deletedAliases.size
        biometric.enqueueFailure("cancelled", cancelSysErr)
        val upgradeBytes = "upgrade-secret".encodeToByteArray()
        var upgradeRes: Result<Unit>? = null
        store.put("acct-cancel-dev", upgradeBytes, "biometryCurrentSet", "Upgrade") { upgradeRes = it }
        assertEquals("cancelled", (requireNotNull(upgradeRes).exceptionOrNull() as SecureStoreException).code)
        assertTrue(upgradeBytes.all { it == 0.toByte() })
        assertEquals(deletedCountBeforeUpgrade, keyBackend.deletedAliases.size)

        var readDev: Result<ByteArray>? = null
        store.get("acct-cancel-dev", "") { readDev = it }
        assertArrayEquals(initialDev, requireNotNull(readDev).getOrThrow())
    }

    @Test
    fun getWithBiometryCurrentSetAndEmptyPromptFailsUnavailableWithoutPrompting() {
        store.put("acct-empty-prompt", "payload".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        val authCallsBeforeGet = biometric.authCallCount
        val decryptInitCallsBeforeGet = keyBackend.rsaDecryptInitCalls

        var result: Result<ByteArray>? = null
        store.get("acct-empty-prompt", "") { result = it }

        val outcome = result!!
        assertTrue(outcome.isFailure)
        val err = outcome.exceptionOrNull() as SecureStoreException
        assertEquals("unavailable", err.code)
        assertEquals(authCallsBeforeGet, biometric.authCallCount)
        assertEquals(decryptInitCallsBeforeGet, keyBackend.rsaDecryptInitCalls)
    }

    @Test
    fun getWithBiometryCurrentSetPromptsAndDecryptsViaFakeCryptoObject() {
        val expected = "synthetic-biometric-data".encodeToByteArray()
        store.put("acct-bio", expected.copyOf(), "biometryCurrentSet", "Enroll") {}

        var result: Result<ByteArray>? = null
        store.get("acct-bio", "Verify identity") { result = it }

        assertEquals(2, biometric.authCallCount)
        assertEquals("Verify identity", biometric.lastPrompt)
        assertEquals("Synthetic Cancel", biometric.lastNegativeButtonText)
        val outcome = result!!
        assertTrue(outcome.isSuccess)
        assertArrayEquals(expected, outcome.getOrThrow())
    }

    @Test
    fun getWithBiometryCurrentSetMapsBiometricFailures() {
        store.put("acct-fail", "payload".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}

        for (code in listOf("cancelled", "unavailable", "failed")) {
            biometric.nextFailureCode = code
            var result: Result<ByteArray>? = null
            store.get("acct-fail", "Prompt") { result = it }

            val outcome = result!!
            assertTrue(outcome.isFailure)
            assertEquals(code, (outcome.exceptionOrNull() as SecureStoreException).code)
        }
    }

    @Test
    fun invalidatedRsaKeyDeletesAliasAndEnvelopeAndReturnsNotFound() {
        store.put("acct-inv", "old-data".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        keyBackend.invalidateAllRsaKeys()
        val authCallsBeforeGet = biometric.authCallCount

        var getResult: Result<ByteArray>? = null
        store.get("acct-inv", "Prompt") { getResult = it }

        val outcome = getResult!!
        assertTrue(outcome.isFailure)
        assertEquals("notFound", (outcome.exceptionOrNull() as SecureStoreException).code)
        assertEquals(authCallsBeforeGet, biometric.authCallCount)
        assertTrue(keyBackend.deletedAliases.any { it.contains(AndroidSecureStore.sha256Hex("acct-inv")) })

        var listResult: Result<List<String>>? = null
        store.list { listResult = it }
        assertEquals(emptyList<String>(), listResult!!.getOrThrow())

        // Re-enrollment after invalidation works cleanly.
        val replacement = "new-data".encodeToByteArray()
        var putResult: Result<Unit>? = null
        store.put("acct-inv", replacement.copyOf(), "biometryCurrentSet", "Re-enroll") { putResult = it }
        assertTrue(putResult!!.isSuccess)
        assertEquals(authCallsBeforeGet + 1, biometric.authCallCount)

        var secondGet: Result<ByteArray>? = null
        store.get("acct-inv", "Prompt") { secondGet = it }
        assertArrayEquals(replacement, secondGet!!.getOrThrow())
    }

    @Test
    fun getMissingAccountReturnsNotFoundWithoutPrompt() {
        var result: Result<ByteArray>? = null
        store.get("missing-acct", "Prompt") { result = it }

        val outcome = result!!
        assertTrue(outcome.isFailure)
        assertEquals("notFound", (outcome.exceptionOrNull() as SecureStoreException).code)
        assertEquals(0, biometric.authCallCount)
    }

    @Test
    fun deviceBoundPolicyWorksWithoutPrompt() {
        val first = "device-one".encodeToByteArray()
        val second = "device-two".encodeToByteArray()

        store.put("acct-dev", first.copyOf(), "whenUnlockedThisDeviceOnly", "") {}
        store.put("acct-dev", second.copyOf(), "whenUnlockedThisDeviceOnly", "") {}

        var result: Result<ByteArray>? = null
        store.get("acct-dev", "") { result = it }

        assertEquals(0, biometric.authCallCount)
        val outcome = result!!
        assertTrue(outcome.isSuccess)
        assertArrayEquals(second, outcome.getOrThrow())

        keyBackend.requireDeviceAuthForSymmetric = true
        var lockedResult: Result<ByteArray>? = null
        store.get("acct-dev", "") { lockedResult = it }
        assertEquals("unavailable", (lockedResult!!.exceptionOrNull() as SecureStoreException).code)
    }

    @Test
    fun listReturnsAccountsWithoutPromptingOrTouchingKeystoreAndIgnoresTempFiles() {
        store.put("../tricky/a", "one".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        store.put("beta", "two".encodeToByteArray(), "whenUnlockedThisDeviceOnly", "") {}
        File(File(tempRoot, "secure_store"), "leftover.dat.tmp").writeText("ignore")

        val authCallsBefore = biometric.authCallCount
        val decryptCallsBefore = keyBackend.rsaDecryptInitCalls + keyBackend.symmetricDecryptCalls
        var listResult: Result<List<String>>? = null
        store.list { listResult = it }

        assertEquals(authCallsBefore, biometric.authCallCount)
        assertEquals(decryptCallsBefore, keyBackend.rsaDecryptInitCalls + keyBackend.symmetricDecryptCalls)
        assertEquals(listOf("../tricky/a", "beta"), listResult!!.getOrThrow())
    }

    @Test
    fun deleteRemovesItemAndSucceedsWhenMissing() {
        store.put("acct-del", "data".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}

        var deleteResult: Result<Unit>? = null
        store.delete("acct-del") { deleteResult = it }
        assertTrue(deleteResult!!.isSuccess)

        var getResult: Result<ByteArray>? = null
        store.get("acct-del", "Prompt") { getResult = it }
        assertEquals("notFound", (getResult!!.exceptionOrNull() as SecureStoreException).code)

        var missingDeleteResult: Result<Unit>? = null
        store.delete("never-existed") { missingDeleteResult = it }
        assertTrue(missingDeleteResult!!.isSuccess)
    }

    @Test
    fun unknownPolicyFailsUnavailableAndDispatchesCallbacksOnMainDispatcher() {
        var putResult: Result<Unit>? = null
        store.put("acct-bad", "data".encodeToByteArray(), "unknownPolicy") { putResult = it }

        val outcome = putResult!!
        assertTrue(outcome.isFailure)
        assertEquals("unavailable", (outcome.exceptionOrNull() as SecureStoreException).code)
        assertFalse(dispatchedCount.isEmpty())
    }

    @Test
    fun biometricCapabilityDelegatesWithoutPromptingAndMapsHardwareAndErrors() {
        biometric.capabilityResult = "fingerprint"
        var capResult: Result<String>? = null
        store.biometricCapability { capResult = it }

        assertEquals("fingerprint", capResult!!.getOrThrow())
        assertEquals(0, biometric.authCallCount)

        assertEquals(
            "fingerprint",
            AndroidBiometricAuthenticator.mapCapabilityFeatures(hasFingerprint = true, hasFace = false),
        )
        assertEquals(
            "faceId",
            AndroidBiometricAuthenticator.mapCapabilityFeatures(hasFingerprint = false, hasFace = true),
        )
        assertEquals(
            "other",
            AndroidBiometricAuthenticator.mapCapabilityFeatures(hasFingerprint = true, hasFace = true),
        )
        assertEquals(
            "cancelled",
            AndroidBiometricAuthenticator.mapBiometricError(BiometricPrompt.ERROR_USER_CANCELED),
        )
        assertEquals(
            "cancelled",
            AndroidBiometricAuthenticator.mapBiometricError(BiometricPrompt.ERROR_NEGATIVE_BUTTON),
        )
        assertEquals(
            "unavailable",
            AndroidBiometricAuthenticator.mapBiometricError(BiometricPrompt.ERROR_NO_BIOMETRICS),
        )
        assertEquals(
            "unavailable",
            AndroidBiometricAuthenticator.mapBiometricError(BiometricPrompt.ERROR_LOCKOUT),
        )
        assertEquals(
            "failed",
            AndroidBiometricAuthenticator.mapBiometricError(BiometricPrompt.ERROR_UNABLE_TO_PROCESS),
        )
        assertEquals(
            mapOf("domain" to "android_biometric", "code" to BiometricPrompt.ERROR_LOCKOUT),
            AndroidBiometricAuthenticator.biometricSystemError(BiometricPrompt.ERROR_LOCKOUT),
        )
    }

    @Test
    fun biometricAndKeystoreErrorsAttachWhitelistedSystemDetailsAndPreservePosixPriority() {
        store.put("acct-bio-err", "secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        biometric.nextFailureCode = "cancelled"
        biometric.nextFailureSystemError = AndroidBiometricAuthenticator.biometricSystemError(
            BiometricPrompt.ERROR_USER_CANCELED,
        )
        var bioGetResult: Result<ByteArray>? = null
        store.get("acct-bio-err", "Prompt") { bioGetResult = it }
        val bioErr = bioGetResult!!.exceptionOrNull() as SecureStoreException
        assertEquals("cancelled", bioErr.code)
        assertEquals(
            mapOf("domain" to "android_biometric", "code" to BiometricPrompt.ERROR_USER_CANCELED),
            bioErr.systemError,
        )

        val putExceptions = listOf(
            InvalidAlgorithmParameterException("invalid-param-secret") to 1,
            ProviderException("provider-secret") to 2,
            KeyStoreException("keystore-secret") to 3,
        )
        for ((failure, expectedCode) in putExceptions) {
            keyBackend.nextRsaGenerateException = failure
            var putResult: Result<Unit>? = null
            store.put("acct-ks-put", "secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") { putResult = it }
            val error = putResult!!.exceptionOrNull() as SecureStoreException
            assertEquals("unavailable", error.code)
            assertEquals(mapOf("domain" to "android_keystore", "code" to expectedCode), error.systemError)
        }
        keyBackend.nextRsaGenerateException = null

        keyBackend.nextSymmetricEncryptException = UserNotAuthenticatedException()
        var devPutResult: Result<Unit>? = null
        store.put("acct-dev-auth", "secret".encodeToByteArray(), "whenUnlockedThisDeviceOnly", "") {
            devPutResult = it
        }
        val devPutErr = devPutResult!!.exceptionOrNull() as SecureStoreException
        assertEquals("unavailable", devPutErr.code)
        assertEquals(mapOf("domain" to "android_keystore", "code" to 5), devPutErr.systemError)
        keyBackend.nextSymmetricEncryptException = null

        // Biometric enrollment invalidation -> notFound + code 4 + purge.
        store.put("acct-inv", "secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        keyBackend.invalidateAllRsaKeys()
        var invResult: Result<ByteArray>? = null
        store.get("acct-inv", "Prompt") { invResult = it }
        val invErr = invResult!!.exceptionOrNull() as SecureStoreException
        assertEquals("notFound", invErr.code)
        assertEquals(mapOf("domain" to "android_keystore", "code" to 4), invErr.systemError)

        // Missing key -> notFound + code 6.
        store.put("acct-miss", "secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        keyBackend.deleteKey("keelune.v1.bio." + sha256Hex("acct-miss"))
        var missResult: Result<ByteArray>? = null
        store.get("acct-miss", "Prompt") { missResult = it }
        val missErr = missResult!!.exceptionOrNull() as SecureStoreException
        assertEquals("notFound", missErr.code)
        assertEquals(mapOf("domain" to "android_keystore", "code" to 6), missErr.systemError)

        // Symmetric get with UserNotAuthenticatedException -> unavailable + code 5.
        store.put("acct-dev-get", "secret".encodeToByteArray(), "whenUnlockedThisDeviceOnly", "") {}
        keyBackend.requireDeviceAuthForSymmetric = true
        var devGetResult: Result<ByteArray>? = null
        store.get("acct-dev-get", "") { devGetResult = it }
        val devGetErr = devGetResult!!.exceptionOrNull() as SecureStoreException
        assertEquals("unavailable", devGetErr.code)
        assertEquals(mapOf("domain" to "android_keystore", "code" to 5), devGetErr.systemError)
        keyBackend.requireDeviceAuthForSymmetric = false

        // Other GeneralSecurityException -> failed + code 7.
        keyBackend.nextSymmetricDecryptException = GeneralSecurityException("cipher-failed-secret")
        var genGetResult: Result<ByteArray>? = null
        store.get("acct-dev-get", "") { genGetResult = it }
        val genGetErr = genGetResult!!.exceptionOrNull() as SecureStoreException
        assertEquals("failed", genGetErr.code)
        assertEquals(mapOf("domain" to "android_keystore", "code" to 7), genGetErr.systemError)
        keyBackend.nextSymmetricDecryptException = null

        // ErrnoException must still take precedence over android_keystore.
        val errnoWrapped = IOException("io", ErrnoException("open", OsConstants.EACCES))
        assertEquals(
            mapOf("domain" to "posix", "code" to OsConstants.EACCES),
            AndroidSecureStore.mapUnexpectedSystemError(errnoWrapped),
        )
        assertNull(AndroidSecureStore.keystoreSystemError(IllegalStateException("plain")))
    }

    @Test
    fun atomicMoveUnsupportedFailsWithoutNonAtomicFallbackAndCleansTempFile() {
        val initial = "initial-secret".encodeToByteArray()
        store.put("acct-atomic", initial.copyOf(), "whenUnlockedThisDeviceOnly") {}

        val failingStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { runnable -> runnable.run() },
            mainDispatcher = { block -> block() },
            atomicMover = { _, _ ->
                throw java.nio.file.AtomicMoveNotSupportedException("src", "dst", "unsupported")
            },
        )

        var putResult: Result<Unit>? = null
        failingStore.put("acct-atomic", "updated-secret".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {
            putResult = it
        }
        val failure = requireNotNull(putResult)
        assertTrue(failure.isFailure)
        assertEquals("failed", (failure.exceptionOrNull() as SecureStoreException).code)

        // Original envelope remains intact and no .tmp files remain.
        var getResult: Result<ByteArray>? = null
        store.get("acct-atomic", "") { getResult = it }
        assertArrayEquals(initial, getResult!!.getOrThrow())
        val leftoverTmps = File(tempRoot, "secure_store").listFiles { f -> f.name.endsWith(".tmp") } ?: emptyArray()
        assertEquals(0, leftoverTmps.size)
    }

    @Test
    fun failedBiometricOverwritePreservesExistingKeyAndReadableEnvelope() {
        val initial = "initial-biometric-secret".encodeToByteArray()
        var firstPut: Result<Unit>? = null
        store.put("acct-bio-atomic", initial.copyOf(), "biometryCurrentSet", "Enroll") { firstPut = it }
        assertTrue(requireNotNull(firstPut).isSuccess)

        val failingStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { runnable -> runnable.run() },
            mainDispatcher = { block -> block() },
            atomicMover = { _, _ ->
                throw java.nio.file.AtomicMoveNotSupportedException("src", "dst", "unsupported")
            },
        )

        var secondPut: Result<Unit>? = null
        failingStore.put("acct-bio-atomic", "replacement-secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {
            secondPut = it
        }
        val failure = requireNotNull(secondPut)
        assertTrue(failure.isFailure)
        assertEquals("failed", (failure.exceptionOrNull() as SecureStoreException).code)

        // Original biometric envelope must remain decryptable using the reused RSA keypair.
        var getResult: Result<ByteArray>? = null
        store.get("acct-bio-atomic", "Prompt") { getResult = it }
        val readOutcome = requireNotNull(getResult)
        assertTrue(readOutcome.isSuccess)
        assertArrayEquals(initial, readOutcome.getOrThrow())
    }

    @Test
    fun repeatedBiometricPutReusesExistingValidKeyAndRebuildsInvalidatedKeyWithAuth() {
        val first = "bio-v1".encodeToByteArray()
        val second = "bio-v2".encodeToByteArray()
        store.put("acct-bio-reuse", first.copyOf(), "biometryCurrentSet", "Enroll") {}
        val alias = "keelune.v1.bio." + sha256Hex("acct-bio-reuse")
        val initialPubKey = keyBackend.getOrCreateRsaPublicKey(alias)

        store.put("acct-bio-reuse", second.copyOf(), "biometryCurrentSet", "Enroll") {}
        assertEquals(initialPubKey, keyBackend.getOrCreateRsaPublicKey(alias))

        var readSecond: Result<ByteArray>? = null
        store.get("acct-bio-reuse", "Prompt") { readSecond = it }
        assertArrayEquals(second, requireNotNull(readSecond).getOrThrow())

        // Invalidated existing alias deletes invalid key, recreates key + cipher, and requires auth before writing.
        keyBackend.invalidateAllRsaKeys()
        biometric.enqueueFailure("cancelled")
        val failedV3 = "bio-v3-cancelled".encodeToByteArray()
        var cancelledPut: Result<Unit>? = null
        store.put("acct-bio-reuse", failedV3, "biometryCurrentSet", "Re-enroll") {
            cancelledPut = it
        }
        assertEquals("cancelled", (requireNotNull(cancelledPut).exceptionOrNull() as SecureStoreException).code)
        assertTrue(failedV3.all { it == 0.toByte() })
        assertTrue(keyBackend.deletedAliases.contains(alias))
        // Old envelope was NOT overwritten on cancelled auth; get with recreated key cannot decrypt old envelope.
        var oldEnvelopeRead: Result<ByteArray>? = null
        store.get("acct-bio-reuse", "Prompt") { oldEnvelopeRead = it }
        assertEquals("failed", (requireNotNull(oldEnvelopeRead).exceptionOrNull() as SecureStoreException).code)

        // Succeeding auth on re-enrollment publishes the new envelope cleanly.
        val replacement = "bio-v4".encodeToByteArray()
        var reEnrollPut: Result<Unit>? = null
        store.put("acct-bio-reuse", replacement.copyOf(), "biometryCurrentSet", "Re-enroll") { reEnrollPut = it }
        assertTrue(requireNotNull(reEnrollPut).isSuccess)

        var readReplacement: Result<ByteArray>? = null
        store.get("acct-bio-reuse", "Prompt") { readReplacement = it }
        assertArrayEquals(replacement, requireNotNull(readReplacement).getOrThrow())
    }

    @Test
    fun formalAndroidKeyStoreBackendReusesValidRsaAliasGeneratesOnlyWhenMissingAndNeverOverwritesInvalid() {
        val rsaGen = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }
        val ecGen = KeyPairGenerator.getInstance("EC").apply { initialize(256) }
        val aesGen = KeyGenerator.getInstance("AES").apply { init(256) }

        val aliases = mutableSetOf<String>()
        val certs = mutableMapOf<String, Certificate>()
        val keys = mutableMapOf<String, Key>()
        val generatedAliases = mutableListOf<String>()
        val deletedAliases = mutableListOf<String>()
        var getKeyError: Throwable? = null
        var cipherInitError: Throwable? = null
        var cipherVerifyCount = 0

        fun fakeCert(pubKey: PublicKey): Certificate = object : Certificate("X.509") {
            override fun getEncoded(): ByteArray = pubKey.encoded
            override fun verify(key: PublicKey?) = Unit
            override fun verify(key: PublicKey?, sigProvider: String?) = Unit
            override fun toString(): String = "SyntheticCert"
            override fun getPublicKey(): PublicKey = pubKey
        }

        val entryAccess = object : KeyStoreEntryAccess {
            override fun containsAlias(alias: String): Boolean = alias in aliases
            override fun getCertificate(alias: String): Certificate? = certs[alias]
            override fun getKey(alias: String): Key? {
                getKeyError?.let { throw it }
                return keys[alias]
            }

            override fun generateRsaPublicKey(alias: String): PublicKey {
                generatedAliases += alias
                val pair = rsaGen.generateKeyPair()
                aliases += alias
                certs[alias] = fakeCert(pair.public)
                keys[alias] = pair.private
                return pair.public
            }

            override fun generateDeviceBoundAesKey(alias: String): SecretKey = aesGen.generateKey()

            override fun deleteEntry(alias: String) {
                if (alias in aliases) {
                    deletedAliases += alias
                    aliases -= alias
                    certs -= alias
                    keys -= alias
                }
            }
        }

        val defaultFactory = AndroidKeyStoreBackend.defaultRsaDecryptCipherFactory()
        val backend = AndroidKeyStoreBackend(
            entryAccess = entryAccess,
            rsaDecryptCipherFactory = { privateKey ->
                cipherVerifyCount += 1
                cipherInitError?.let { throw it }
                defaultFactory(privateKey)
            },
        )

        // 1. Absent alias generates exactly once.
        val firstPub = backend.getOrCreateRsaPublicKey("alias-valid")
        assertEquals(listOf("alias-valid"), generatedAliases)
        assertTrue(aliases.contains("alias-valid"))

        // 2. Existing valid alias reuses existing RSAPublicKey and validates PrivateKey via Cipher.init without regenerating.
        val reusedPub = backend.getOrCreateRsaPublicKey("alias-valid")
        assertEquals(firstPub, reusedPub)
        assertEquals(1, generatedAliases.size)
        assertEquals(1, cipherVerifyCount)
        assertTrue(deletedAliases.isEmpty())

        // 3. Invalid states must fail without generating or deleting the existing alias.
        val genCountBeforeInvalid = generatedAliases.size

        // 3a. Missing certificate.
        aliases += "alias-no-cert"
        keys["alias-no-cert"] = rsaGen.generateKeyPair().private
        assertThrowsKeyStoreFailure { backend.getOrCreateRsaPublicKey("alias-no-cert") }

        // 3b. Non-RSA certificate public key.
        aliases += "alias-ec-cert"
        certs["alias-ec-cert"] = fakeCert(ecGen.generateKeyPair().public)
        keys["alias-ec-cert"] = rsaGen.generateKeyPair().private
        assertThrowsKeyStoreFailure { backend.getOrCreateRsaPublicKey("alias-ec-cert") }

        // 3c. Missing private key.
        aliases += "alias-no-priv"
        certs["alias-no-priv"] = fakeCert(rsaGen.generateKeyPair().public)
        assertThrowsKeyStoreFailure { backend.getOrCreateRsaPublicKey("alias-no-priv") }

        // 3d. Wrong key entry type (SecretKey instead of PrivateKey).
        aliases += "alias-secret-key"
        certs["alias-secret-key"] = fakeCert(rsaGen.generateKeyPair().public)
        keys["alias-secret-key"] = aesGen.generateKey()
        assertThrowsKeyStoreFailure { backend.getOrCreateRsaPublicKey("alias-secret-key") }

        // 3e. UnrecoverableKeyException on getKey.
        getKeyError = UnrecoverableKeyException("corrupt")
        try {
            backend.getOrCreateRsaPublicKey("alias-valid")
            throw AssertionError("expected UnrecoverableKeyException")
        } catch (_: UnrecoverableKeyException) {
        } finally {
            getKeyError = null
        }

        // 3f. KeyPermanentlyInvalidatedException / UserNotAuthenticatedException / KeyStoreException / ProviderException on Cipher.init.
        for (cipherErr in listOf(
            KeyPermanentlyInvalidatedException(),
            UserNotAuthenticatedException(),
            KeyStoreException("ks"),
            ProviderException("provider"),
        )) {
            cipherInitError = cipherErr
            try {
                backend.getOrCreateRsaPublicKey("alias-valid")
                throw AssertionError("expected ${cipherErr::class.simpleName}")
            } catch (thrown: Throwable) {
                assertTrue(cipherErr::class.java.isInstance(thrown))
            } finally {
                cipherInitError = null
            }
        }

        assertEquals(genCountBeforeInvalid, generatedAliases.size)
        assertTrue(deletedAliases.isEmpty())

        // 4. Wiring formal AndroidKeyStoreBackend into AndroidSecureStore maps Unrecoverable/UserNotAuth/KeyStore/Provider put failures to unavailable without deleting alias.
        val formalStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = backend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { runnable -> runnable.run() },
            mainDispatcher = { block -> block() },
        )
        val initialSecret = "formal-secret-v1".encodeToByteArray()
        var okPut: Result<Unit>? = null
        formalStore.put("acct-formal", initialSecret.copyOf(), "biometryCurrentSet", "Enroll") { okPut = it }
        assertTrue(requireNotNull(okPut).isSuccess)

        val expectedCases: List<Pair<() -> Unit, Int>> = listOf(
            Pair({ getKeyError = UnrecoverableKeyException("unrec") }, 7),
            Pair({ cipherInitError = UserNotAuthenticatedException() }, 5),
            Pair({ cipherInitError = KeyStoreException("ks") }, 3),
            Pair({ cipherInitError = ProviderException("prov") }, 2),
        )
        for ((inject, expectedCode) in expectedCases) {
            inject()
            var failPut: Result<Unit>? = null
            try {
                formalStore.put("acct-formal", "formal-secret-v2".encodeToByteArray(), "biometryCurrentSet", "Enroll") {
                    failPut = it
                }
            } finally {
                getKeyError = null
                cipherInitError = null
            }
            val err = requireNotNull(failPut).exceptionOrNull() as SecureStoreException
            assertEquals("unavailable", err.code)
            assertEquals(mapOf("domain" to "android_keystore", "code" to expectedCode), err.systemError)
        }
        assertTrue(deletedAliases.isEmpty())

        // Once transient error clears, original envelope is still readable.
        var readBack: Result<ByteArray>? = null
        formalStore.get("acct-formal", "Prompt") { readBack = it }
        assertArrayEquals(initialSecret, requireNotNull(readBack).getOrThrow())

        // Persistent KeyPermanentlyInvalidatedException deletes invalid alias, attempts recreation, and surfaces unavailable code 4.
        cipherInitError = KeyPermanentlyInvalidatedException()
        var invPut: Result<Unit>? = null
        try {
            formalStore.put("acct-formal", "formal-secret-v3".encodeToByteArray(), "biometryCurrentSet", "Enroll") {
                invPut = it
            }
        } finally {
            cipherInitError = null
        }
        val invPutErr = requireNotNull(invPut).exceptionOrNull() as SecureStoreException
        assertEquals("unavailable", invPutErr.code)
        assertEquals(mapOf("domain" to "android_keystore", "code" to 4), invPutErr.systemError)
        assertTrue(deletedAliases.contains("keelune.v1.bio." + sha256Hex("acct-formal")))
    }

    private fun assertThrowsKeyStoreFailure(block: () -> Unit) {
        try {
            block()
            throw AssertionError("expected KeyStoreException")
        } catch (_: KeyStoreException) {
        }
    }

    @Test
    fun listAndBiometricCapabilityAndKeystoreErrorsDoNotSwallowFailures() {
        // Corrupt .dat file in secure_store fails list() instead of being silently ignored.
        val storeDir = File(tempRoot, "secure_store").apply { mkdirs() }
        File(storeDir, "corrupt.dat").writeBytes(byteArrayOf(0x00, 0x01, 0x02))
        var listResult: Result<List<String>>? = null
        store.list { listResult = it }
        val listOutcome = requireNotNull(listResult)
        assertTrue(listOutcome.isFailure)
        assertEquals("failed", (listOutcome.exceptionOrNull() as SecureStoreException).code)

        // Biometric capability exception returns failed instead of pretending unavailable.
        biometric.nextCapabilityException = SecurityException("denied")
        var capResult: Result<String>? = null
        store.biometricCapability { capResult = it }
        val capOutcome = requireNotNull(capResult)
        assertTrue(capOutcome.isFailure)
        assertEquals("failed", (capOutcome.exceptionOrNull() as SecureStoreException).code)
        biometric.nextCapabilityException = null

        // KeyStoreException during RSA decrypt init returns unavailable with android_keystore code 3.
        store.put("acct-bio-ks", "secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        keyBackend.nextRsaDecryptException = KeyStoreException("keystore-unavailable")
        var bioErrResult: Result<ByteArray>? = null
        store.get("acct-bio-ks", "Prompt") { bioErrResult = it }
        val bioErr = bioErrResult!!.exceptionOrNull() as SecureStoreException
        assertEquals("unavailable", bioErr.code)
        assertEquals(mapOf("domain" to "android_keystore", "code" to 3), bioErr.systemError)
    }

    @Test
    fun closeWithInFlightBiometricSettlesCancelledOnceAndIgnoresLateCallbacksWithoutMainRejection() {
        val realExecutor = Executors.newSingleThreadExecutor()
        val pendingBio = FakeBiometricAuthenticator(deferCallback = true)
        val authStarted = CountDownLatch(2)
        val mainDispatches = mutableListOf<Runnable>()
        val storeWithRealExecutor = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = object : BiometricAuthenticator {
                override fun capability(): String = pendingBio.capability()
                override fun authenticate(
                    prompt: String,
                    negativeButtonText: String,
                    cipher: Cipher,
                    callback: (BiometricAuthResult) -> Unit,
                ): BiometricAuthHandle {
                    val handle = pendingBio.authenticate(prompt, negativeButtonText, cipher, callback)
                    authStarted.countDown()
                    return handle
                }
            },
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = realExecutor,
            mainDispatcher = { block ->
                mainDispatches += Runnable(block)
                block()
            },
        )
        try {
            val seedLatch = CountDownLatch(1)
            pendingBio.enqueueSuccess()
            storeWithRealExecutor.put("acct-close-race", "synthetic-data".encodeToByteArray(), "biometryCurrentSet", "Enroll") {
                seedLatch.countDown()
            }
            assertTrue(seedLatch.await(5, TimeUnit.SECONDS))

            val results = mutableListOf<Result<ByteArray>>()
            storeWithRealExecutor.get("acct-close-race", "Verify") { results += it }
            assertTrue(authStarted.await(5, TimeUnit.SECONDS))

            storeWithRealExecutor.close()
            assertEquals(1, pendingBio.cancelCount)
            // Late BiometricPrompt callback arriving on main thread after close/shutdown must not throw or double-settle.
            pendingBio.deliverDeferredSuccess()
            pendingBio.deliverDeferredFailure("failed")

            assertEquals(1, results.size)
            val err = results.single().exceptionOrNull() as SecureStoreException
            assertEquals("cancelled", err.code)
        } finally {
            realExecutor.shutdownNow()
        }
    }

    @Test
    fun closeCancelsActiveBiometricHandleOnMainDispatcherAndHandlesConcurrentAuthReturn() {
        val queuedMain = ArrayDeque<Runnable>()
        val cancelThreads = mutableListOf<String>()
        val mainExecutor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "synthetic-main-thread")
        }
        val deferredBio = FakeBiometricAuthenticator(
            deferCallback = true,
            onCancel = { cancelThreads += Thread.currentThread().name },
        )
        val storeWithQueuedMain = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = deferredBio,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { it.run() },
            mainDispatcher = { block -> queuedMain.addLast(Runnable(block)) },
        )
        try {
            deferredBio.enqueueSuccess()
            storeWithQueuedMain.put("acct-main-cancel", "secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
            while (queuedMain.isNotEmpty()) queuedMain.removeFirst().run()

            val getResults = mutableListOf<Result<ByteArray>>()
            storeWithQueuedMain.get("acct-main-cancel", "Prompt") { getResults += it }
            // Drain only the authenticate launch on main thread; callback stays deferred.
            assertEquals(1, queuedMain.size)
            queuedMain.removeFirst().run()
            assertEquals(2, deferredBio.authCallCount)

            // Call close() from a background thread; handle.cancel() must be dispatched onto mainDispatcher, not inline.
            val closeLatch = CountDownLatch(1)
            Thread {
                storeWithQueuedMain.close()
                closeLatch.countDown()
            }.start()
            assertTrue(closeLatch.await(5, TimeUnit.SECONDS))
            assertTrue("handle.cancel() must not run directly on caller background thread", cancelThreads.isEmpty())

            // Run queued main dispatches on synthetic main thread -> handle cancels on main thread and settles once.
            val drainedOnMain = CountDownLatch(1)
            mainExecutor.execute {
                while (queuedMain.isNotEmpty()) queuedMain.removeFirst().run()
                drainedOnMain.countDown()
            }
            assertTrue(drainedOnMain.await(5, TimeUnit.SECONDS))
            assertEquals(listOf("synthetic-main-thread"), cancelThreads)
            assertEquals(1, getResults.size)
            assertEquals("cancelled", (getResults.single().exceptionOrNull() as SecureStoreException).code)
        } finally {
            mainExecutor.shutdownNow()
        }
    }

    @Test
    fun discardedPlaintextFromSettledCancelledGetIsImmediatelyZeroized() {
        val realExecutor = Executors.newSingleThreadExecutor()
        val decryptEntered = CountDownLatch(1)
        val allowDecryptReturn = CountDownLatch(1)
        var capturedPlaintext: ByteArray? = null
        val wrappedBackend = object : KeyBackend by keyBackend {
            override fun decryptWithSymmetricKey(
                alias: String,
                iv: ByteArray,
                ciphertext: ByteArray,
                aad: ByteArray?,
            ): ByteArray {
                val plain = keyBackend.decryptWithSymmetricKey(alias, iv, ciphertext, aad)
                capturedPlaintext = plain
                decryptEntered.countDown()
                assertTrue(allowDecryptReturn.await(5, TimeUnit.SECONDS))
                return plain
            }
        }
        val barrierStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = wrappedBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = realExecutor,
            mainDispatcher = { block -> block() },
        )
        try {
            val seedLatch = CountDownLatch(1)
            barrierStore.put("acct-wipe-discard", "synthetic-wipe-secret".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {
                seedLatch.countDown()
            }
            assertTrue(seedLatch.await(5, TimeUnit.SECONDS))

            val getResults = mutableListOf<Result<ByteArray>>()
            barrierStore.get("acct-wipe-discard", "") { getResults += it }
            assertTrue(decryptEntered.await(5, TimeUnit.SECONDS))

            // Close settles op as cancelled first; worker then calls op.settle(Result.success(plain)) and must wipe plain.
            barrierStore.close()
            allowDecryptReturn.countDown()
            realExecutor.shutdown()
            assertTrue(realExecutor.awaitTermination(5, TimeUnit.SECONDS))

            assertEquals(1, getResults.size)
            assertEquals("cancelled", (getResults.single().exceptionOrNull() as SecureStoreException).code)
            val plain = requireNotNull(capturedPlaintext)
            assertTrue(plain.isNotEmpty())
            assertTrue("Discarded plaintext ByteArray must be wiped on settle CAS failure", plain.all { it == 0.toByte() })
        } finally {
            allowDecryptReturn.countDown()
            realExecutor.shutdownNow()
        }
    }

    @Test
    fun closeBetweenWorkerSettleAndQueuedMainDeliveryZeroizesPlaintextAndDeliversCancelledOnce() {
        val queuedMain = ArrayDeque<Runnable>()
        var capturedPlaintext: ByteArray? = null
        val wrappedBackend = object : KeyBackend by keyBackend {
            override fun decryptWithSymmetricKey(
                alias: String,
                iv: ByteArray,
                ciphertext: ByteArray,
                aad: ByteArray?,
            ): ByteArray {
                val plain = keyBackend.decryptWithSymmetricKey(alias, iv, ciphertext, aad)
                capturedPlaintext = plain
                return plain
            }
        }
        val queuedMainStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = wrappedBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { it.run() },
            mainDispatcher = { block -> queuedMain.addLast(Runnable(block)) },
        )
        queuedMainStore.put("acct-queued-close", "synthetic-queued-secret".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {}
        assertEquals(1, queuedMain.size)
        queuedMain.removeFirst().run()

        val getResults = mutableListOf<Result<ByteArray>>()
        queuedMainStore.get("acct-queued-close", "") { getResults += it }
        // Worker finished and queued deliver onto mainDispatcher, but main has not executed yet.
        assertEquals(1, queuedMain.size)
        assertTrue(getResults.isEmpty())

        // Close occurs before queued main delivery runs.
        queuedMainStore.close()
        while (queuedMain.isNotEmpty()) {
            queuedMain.removeFirst().run()
        }

        assertEquals(1, getResults.size)
        assertTrue(getResults.single().isFailure)
        assertEquals("cancelled", (getResults.single().exceptionOrNull() as SecureStoreException).code)
        val plain = requireNotNull(capturedPlaintext)
        assertTrue(plain.isNotEmpty())
        assertTrue("Queued plaintext must be wiped if store closes before main delivery", plain.all { it == 0.toByte() })
    }

    @Test
    fun entrypointsAfterCloseSettleCancelledOnceAndZeroizePutBytes() {
        val realExecutor = Executors.newSingleThreadExecutor()
        val storeWithRealExecutor = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = realExecutor,
            mainDispatcher = { block -> block() },
        )
        storeWithRealExecutor.close()
        storeWithRealExecutor.close()

        val secret = "after-close-secret".encodeToByteArray()
        val putResults = mutableListOf<Result<Unit>>()
        val getResults = mutableListOf<Result<ByteArray>>()
        val deleteResults = mutableListOf<Result<Unit>>()
        val listResults = mutableListOf<Result<List<String>>>()
        val capResults = mutableListOf<Result<String>>()

        storeWithRealExecutor.put("acct-closed", secret, "biometryCurrentSet", "Enroll") { putResults += it }
        storeWithRealExecutor.get("acct-closed", "Prompt") { getResults += it }
        storeWithRealExecutor.delete("acct-closed") { deleteResults += it }
        storeWithRealExecutor.list { listResults += it }
        storeWithRealExecutor.biometricCapability { capResults += it }

        assertTrue(secret.all { it == 0.toByte() })
        assertEquals("cancelled", (putResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("cancelled", (getResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("cancelled", (deleteResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("cancelled", (listResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("cancelled", (capResults.single().exceptionOrNull() as SecureStoreException).code)
    }

    @Test
    fun rejectedExecutionWhileOpenSettlesFailedOnceAcrossAllEntrypointsAndPostAuthResume() {
        val rejectingExecutor = Executor { throw RejectedExecutionException("pool-full") }
        val storeRejecting = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = rejectingExecutor,
            mainDispatcher = { block -> block() },
        )

        val secret = "rejected-secret".encodeToByteArray()
        val putResults = mutableListOf<Result<Unit>>()
        val getResults = mutableListOf<Result<ByteArray>>()
        val deleteResults = mutableListOf<Result<Unit>>()
        val listResults = mutableListOf<Result<List<String>>>()
        val capResults = mutableListOf<Result<String>>()

        storeRejecting.put("acct-rej", secret, "whenUnlockedThisDeviceOnly") { putResults += it }
        storeRejecting.get("acct-rej", "") { getResults += it }
        storeRejecting.delete("acct-rej") { deleteResults += it }
        storeRejecting.list { listResults += it }
        storeRejecting.biometricCapability { capResults += it }

        assertTrue(secret.all { it == 0.toByte() })
        assertEquals("failed", (putResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("failed", (getResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("failed", (deleteResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("failed", (listResults.single().exceptionOrNull() as SecureStoreException).code)
        assertEquals("failed", (capResults.single().exceptionOrNull() as SecureStoreException).code)

        // Post-auth resume when workerExecutor rejects while store is open must also settle failed once.
        store.put("acct-post-auth-rej", "secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {}
        var submitCount = 0
        val pendingBio = FakeBiometricAuthenticator(deferCallback = true)
        val failOnSecondSubmitStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = pendingBio,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { runnable ->
                submitCount += 1
                if (submitCount >= 2) {
                    throw RejectedExecutionException("shutting-down")
                }
                runnable.run()
            },
            mainDispatcher = { block -> block() },
        )
        val postAuthResults = mutableListOf<Result<ByteArray>>()
        failOnSecondSubmitStore.get("acct-post-auth-rej", "Prompt") { postAuthResults += it }
        pendingBio.deliverDeferredSuccess()
        assertEquals(1, postAuthResults.size)
        assertEquals("failed", (postAuthResults.single().exceptionOrNull() as SecureStoreException).code)
    }

    @Test
    fun writesKlssV2WithCanonicalAadAndReadsLegacyV1Envelopes() {
        // 1. Legacy KLSS v1 envelopes (without AAD) remain readable for both policies.
        val v1BioAccount = "acct-v1-bio"
        val v1BioSecret = "synthetic-v1-bio".encodeToByteArray()
        val bioAlias = "keelune.v1.bio." + sha256Hex(v1BioAccount)
        val pubKey = keyBackend.getOrCreateRsaPublicKey(bioAlias)
        val dek = ByteArray(32) { (it + 1).toByte() }
        val bioIv = ByteArray(12) { (it + 10).toByte() }
        val bioCipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION).apply {
            init(Cipher.ENCRYPT_MODE, javax.crypto.spec.SecretKeySpec(dek, "AES"), GCMParameterSpec(128, bioIv))
        }.doFinal(v1BioSecret)
        val wrappedDek = Cipher.getInstance(AndroidKeyStoreBackend.RSA_OAEP_TRANSFORMATION).apply {
            init(Cipher.ENCRYPT_MODE, pubKey, AndroidKeyStoreBackend.rsaOaepSpec())
        }.doFinal(dek)
        val storeDir = File(tempRoot, "secure_store").apply { mkdirs() }
        File(storeDir, sha256Hex(v1BioAccount) + ".dat").writeBytes(
            encodeTestEnvelope(1, v1BioAccount, "biometryCurrentSet", bioIv, wrappedDek, bioCipher),
        )

        val v1DevAccount = "acct-v1-dev"
        val v1DevSecret = "synthetic-v1-dev".encodeToByteArray()
        val devAlias = "keelune.v1.dev." + sha256Hex(v1DevAccount)
        val devEncrypted = keyBackend.encryptWithSymmetricKey(devAlias, v1DevSecret)
        File(storeDir, sha256Hex(v1DevAccount) + ".dat").writeBytes(
            encodeTestEnvelope(
                1,
                v1DevAccount,
                "whenUnlockedThisDeviceOnly",
                devEncrypted.iv,
                ByteArray(0),
                devEncrypted.ciphertext,
            ),
        )

        var v1BioRead: Result<ByteArray>? = null
        store.get(v1BioAccount, "Prompt") { v1BioRead = it }
        assertArrayEquals(v1BioSecret, requireNotNull(v1BioRead).getOrThrow())

        var v1DevRead: Result<ByteArray>? = null
        store.get(v1DevAccount, "") { v1DevRead = it }
        assertArrayEquals(v1DevSecret, requireNotNull(v1DevRead).getOrThrow())

        // 2. New writes emit KLSS v2 envelopes bound with canonical (version/account/policy) AAD.
        val v2BioAccount = "acct-v2-bio"
        val v2BioSecret = "synthetic-v2-bio".encodeToByteArray()
        store.put(v2BioAccount, v2BioSecret.copyOf(), "biometryCurrentSet", "Enroll") {}
        val v2BioFile = File(storeDir, sha256Hex(v2BioAccount) + ".dat")
        val v2BioRaw = v2BioFile.readBytes()
        assertEquals(0x4B.toByte(), v2BioRaw[0])
        assertEquals(0x4C.toByte(), v2BioRaw[1])
        assertEquals(0x53.toByte(), v2BioRaw[2])
        assertEquals(0x53.toByte(), v2BioRaw[3])
        assertEquals(2.toByte(), v2BioRaw[4])

        // Downgrading version byte 2 -> 1 in header must fail GCM AAD authentication.
        val downgradedBio = v2BioRaw.copyOf().apply { this[4] = 1 }
        v2BioFile.writeBytes(downgradedBio)
        var downgradedBioRead: Result<ByteArray>? = null
        store.get(v2BioAccount, "Prompt") { downgradedBioRead = it }
        assertEquals("failed", (requireNotNull(downgradedBioRead).exceptionOrNull() as SecureStoreException).code)
        v2BioFile.writeBytes(v2BioRaw)

        val v2DevAccount = "acct-v2-dev"
        val v2DevSecret = "synthetic-v2-dev".encodeToByteArray()
        store.put(v2DevAccount, v2DevSecret.copyOf(), "whenUnlockedThisDeviceOnly") {}
        val v2DevFile = File(storeDir, sha256Hex(v2DevAccount) + ".dat")
        val v2DevRaw = v2DevFile.readBytes()
        assertEquals(2.toByte(), v2DevRaw[4])

        // Downgrading version byte 2 -> 1 or tampering account/policy in header must fail GCM AAD authentication.
        val downgradedDev = v2DevRaw.copyOf().apply { this[4] = 1 }
        v2DevFile.writeBytes(downgradedDev)
        var downgradedDevRead: Result<ByteArray>? = null
        store.get(v2DevAccount, "") { downgradedDevRead = it }
        assertEquals("failed", (requireNotNull(downgradedDevRead).exceptionOrNull() as SecureStoreException).code)

        // Mutate one byte inside the stored account string (before policy) while preserving file path & ciphertext.
        val tamperedDevAccount = v2DevRaw.copyOf().apply { this[9 + 4] = 'X'.code.toByte() }
        v2DevFile.writeBytes(tamperedDevAccount)
        var tamperedDevRead: Result<ByteArray>? = null
        store.get(v2DevAccount, "") { tamperedDevRead = it }
        assertEquals("notFound", (requireNotNull(tamperedDevRead).exceptionOrNull() as SecureStoreException).code)
        v2DevFile.writeBytes(v2DevRaw)

        // Tamper policy bytes in biometric envelope (keep account unchanged so AAD mismatches policy).
        val bioParts = decodeTestEnvelopeParts(v2BioRaw)
        v2BioFile.writeBytes(
            encodeTestEnvelope(2, v2BioAccount, "biometryCurrentXet", bioParts.iv, bioParts.wrappedKey, bioParts.ciphertext),
        )
        var tamperedBioPolicyRead: Result<ByteArray>? = null
        store.get(v2BioAccount, "Prompt") { tamperedBioPolicyRead = it }
        assertEquals("unavailable", (requireNotNull(tamperedBioPolicyRead).exceptionOrNull() as SecureStoreException).code)
        v2BioFile.writeBytes(v2BioRaw)

        // Direct KeyBackend AAD mismatch on account or policy fails AES-GCM tag verification.
        val expectedAad = encodeTestAad(2, v2DevAccount, "whenUnlockedThisDeviceOnly")
        val devParts = decodeTestEnvelopeParts(v2DevRaw)
        assertArrayEquals(
            v2DevSecret,
            keyBackend.decryptWithSymmetricKey("keelune.v1.dev." + sha256Hex(v2DevAccount), devParts.iv, devParts.ciphertext, expectedAad),
        )
        try {
            keyBackend.decryptWithSymmetricKey(
                "keelune.v1.dev." + sha256Hex(v2DevAccount),
                devParts.iv,
                devParts.ciphertext,
                encodeTestAad(2, v2DevAccount, "biometryCurrentSet"),
            )
            throw AssertionError("expected AEADBadTagException on mismatched policy AAD")
        } catch (_: javax.crypto.AEADBadTagException) {
        }
        try {
            keyBackend.decryptWithSymmetricKey(
                "keelune.v1.dev." + sha256Hex(v2DevAccount),
                devParts.iv,
                devParts.ciphertext,
                encodeTestAad(2, "acct-v2-dev-other", "whenUnlockedThisDeviceOnly"),
            )
            throw AssertionError("expected AEADBadTagException on mismatched account AAD")
        } catch (_: javax.crypto.AEADBadTagException) {
        }

        // Also verify same-policy account substitution in envelope fails account check.
        v2DevFile.writeBytes(
            encodeTestEnvelope(2, "acct-v2-dev-other", "whenUnlockedThisDeviceOnly", devParts.iv, ByteArray(0), devParts.ciphertext),
        )
        var swappedAccountRead: Result<ByteArray>? = null
        store.get(v2DevAccount, "") { swappedAccountRead = it }
        assertEquals("notFound", (requireNotNull(swappedAccountRead).exceptionOrNull() as SecureStoreException).code)
        v2DevFile.writeBytes(v2DevRaw)

        var v2BioOk: Result<ByteArray>? = null
        store.get(v2BioAccount, "Prompt") { v2BioOk = it }
        assertArrayEquals(v2BioSecret, requireNotNull(v2BioOk).getOrThrow())

        var v2DevOk: Result<ByteArray>? = null
        store.get(v2DevAccount, "") { v2DevOk = it }
        assertArrayEquals(v2DevSecret, requireNotNull(v2DevOk).getOrThrow())
    }

    @Test
    fun unrecoverableKeyAndEntryExceptionsOnGetFailUnavailableWithCode7WithoutDeletingAlias() {
        val rsaGen = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }
        val aesGen = KeyGenerator.getInstance("AES").apply { init(256) }
        val aliases = mutableSetOf<String>()
        val certs = mutableMapOf<String, Certificate>()
        val keys = mutableMapOf<String, Key>()
        val deletedAliases = mutableListOf<String>()
        var getKeyError: Throwable? = null

        fun fakeCert(pubKey: PublicKey): Certificate = object : Certificate("X.509") {
            override fun getEncoded(): ByteArray = pubKey.encoded
            override fun verify(key: PublicKey?) = Unit
            override fun verify(key: PublicKey?, sigProvider: String?) = Unit
            override fun toString(): String = "SyntheticCert"
            override fun getPublicKey(): PublicKey = pubKey
        }

        val entryAccess = object : KeyStoreEntryAccess {
            override fun containsAlias(alias: String): Boolean = alias in aliases
            override fun getCertificate(alias: String): Certificate? = certs[alias]
            override fun getKey(alias: String): Key? {
                getKeyError?.let { throw it }
                return keys[alias]
            }

            override fun generateRsaPublicKey(alias: String): PublicKey {
                val pair = rsaGen.generateKeyPair()
                aliases += alias
                certs[alias] = fakeCert(pair.public)
                keys[alias] = pair.private
                return pair.public
            }

            override fun generateDeviceBoundAesKey(alias: String): SecretKey {
                val key = aesGen.generateKey()
                aliases += alias
                keys[alias] = key
                return key
            }

            override fun deleteEntry(alias: String) {
                if (alias in aliases) {
                    deletedAliases += alias
                    aliases -= alias
                    certs -= alias
                    keys -= alias
                }
            }
        }

        val backend = AndroidKeyStoreBackend(entryAccess = entryAccess)
        val formalStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = backend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { it.run() },
            mainDispatcher = { it() },
        )

        val bioSecret = "bio-unrec-secret".encodeToByteArray()
        val devSecret = "dev-unrec-secret".encodeToByteArray()
        formalStore.put("acct-unrec-bio", bioSecret.copyOf(), "biometryCurrentSet", "Enroll") {}
        formalStore.put("acct-unrec-dev", devSecret.copyOf(), "whenUnlockedThisDeviceOnly", "") {}
        val authCallsBeforeErrors = biometric.authCallCount

        for (failure in listOf(
            java.security.UnrecoverableKeyException("unrecoverable-key"),
            java.security.UnrecoverableEntryException("unrecoverable-entry"),
        )) {
            getKeyError = failure
            try {
                var bioRes: Result<ByteArray>? = null
                formalStore.get("acct-unrec-bio", "Prompt") { bioRes = it }
                val bioErr = requireNotNull(bioRes).exceptionOrNull() as SecureStoreException
                assertEquals("unavailable", bioErr.code)
                assertEquals(mapOf("domain" to "android_keystore", "code" to 7), bioErr.systemError)

                var devRes: Result<ByteArray>? = null
                formalStore.get("acct-unrec-dev", "") { devRes = it }
                val devErr = requireNotNull(devRes).exceptionOrNull() as SecureStoreException
                assertEquals("unavailable", devErr.code)
                assertEquals(mapOf("domain" to "android_keystore", "code" to 7), devErr.systemError)

                var devPutRes: Result<Unit>? = null
                formalStore.put("acct-unrec-dev", "new".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {
                    devPutRes = it
                }
                val devPutErr = requireNotNull(devPutRes).exceptionOrNull() as SecureStoreException
                assertEquals("unavailable", devPutErr.code)
                assertEquals(mapOf("domain" to "android_keystore", "code" to 7), devPutErr.systemError)
            } finally {
                getKeyError = null
            }
        }

        assertTrue("Aliases must not be deleted on UnrecoverableKey/EntryException", deletedAliases.isEmpty())
        assertEquals(authCallsBeforeErrors, biometric.authCallCount)

        // Once transient Unrecoverable* error clears, original entries remain readable.
        var bioOk: Result<ByteArray>? = null
        formalStore.get("acct-unrec-bio", "Prompt") { bioOk = it }
        assertArrayEquals(bioSecret, requireNotNull(bioOk).getOrThrow())

        var devOk: Result<ByteArray>? = null
        formalStore.get("acct-unrec-dev", "") { devOk = it }
        assertArrayEquals(devSecret, requireNotNull(devOk).getOrThrow())
    }

    @Test
    fun listFailsWholeOnCorruptDatFilesAndReadsAccountHeaderBoundedWithoutFullCiphertext() {
        store.put("acct-valid-1", "secret-1".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {}
        val storeDir = File(tempRoot, "secure_store")

        // Mixed valid + corrupt .dat (invalid UTF-8 in account chunk) must fail whole list(), not partial success.
        val invalidUtf8Header = byteArrayOf(
            0x4B, 0x4C, 0x53, 0x53, // KLSS
            2, // v2
            0, 0, 0, 2, // len = 2
            0xFF.toByte(), 0xFE.toByte(),
        )
        val corruptUtf8File = File(storeDir, "corrupt-utf8.dat").apply { writeBytes(invalidUtf8Header) }
        var utf8List: Result<List<String>>? = null
        store.list { utf8List = it }
        val utf8Outcome = requireNotNull(utf8List)
        assertTrue(utf8Outcome.isFailure)
        assertEquals("failed", (utf8Outcome.exceptionOrNull() as SecureStoreException).code)
        corruptUtf8File.delete()

        // Empty account chunk in .dat must fail whole list().
        val emptyAccountHeader = byteArrayOf(
            0x4B, 0x4C, 0x53, 0x53,
            2,
            0, 0, 0, 0,
        )
        val emptyAcctFile = File(storeDir, "empty-acct.dat").apply { writeBytes(emptyAccountHeader) }
        var emptyAcctList: Result<List<String>>? = null
        store.list { emptyAcctList = it }
        val emptyAcctOutcome = requireNotNull(emptyAcctList)
        assertTrue(emptyAcctOutcome.isFailure)
        assertEquals("failed", (emptyAcctOutcome.exceptionOrNull() as SecureStoreException).code)
        emptyAcctFile.delete()

        // Bounded stream readAccountHeader must stop right after account header without reading full ciphertext.
        val fullV2 = encodeTestEnvelope(
            version = 2,
            account = "acct-bounded",
            policy = "whenUnlockedThisDeviceOnly",
            iv = ByteArray(12),
            wrappedKey = ByteArray(0),
            ciphertext = ByteArray(64 * 1024) { 0x5A },
        )
        val expectedHeaderBytes = 4 + 1 + 4 + "acct-bounded".toByteArray(Charsets.UTF_8).size
        var bytesRead = 0
        val guardedStream = object : java.io.InputStream() {
            private var pos = 0
            override fun read(): Int {
                if (pos >= expectedHeaderBytes) {
                    throw AssertionError("readAccountHeader must not read past account header (pos=$pos)")
                }
                bytesRead += 1
                return fullV2[pos++].toInt() and 0xFF
            }

            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (pos >= expectedHeaderBytes) {
                    throw AssertionError("readAccountHeader must not read past account header (pos=$pos)")
                }
                val allowed = minOf(len, expectedHeaderBytes - pos)
                System.arraycopy(fullV2, pos, b, off, allowed)
                pos += allowed
                bytesRead += allowed
                return allowed
            }
        }
        assertEquals("acct-bounded", AndroidSecureStore.readAccountHeader(guardedStream))
        assertEquals(expectedHeaderBytes, bytesRead)
    }

    @Test
    fun trimsPromptRejectsBlankPromptUnavailableAndMapsEmptyAccountToInvalidArgument() {
        val secret = "prompt-trim-secret".encodeToByteArray()
        store.put("acct-prompt", secret.copyOf(), "biometryCurrentSet", "  Enroll Trim \n") {}
        assertEquals("Enroll Trim", biometric.lastPrompt)
        val authCallsBeforeGet = biometric.authCallCount
        val decryptInitCallsBeforeGet = keyBackend.rsaDecryptInitCalls

        // Whitespace-only prompt trims to empty -> unavailable without prompting or touching RSA key.
        var wsGet: Result<ByteArray>? = null
        store.get("acct-prompt", "  \t\n  ") { wsGet = it }
        assertEquals("unavailable", (requireNotNull(wsGet).exceptionOrNull() as SecureStoreException).code)
        assertEquals(authCallsBeforeGet, biometric.authCallCount)
        assertEquals(decryptInitCallsBeforeGet, keyBackend.rsaDecryptInitCalls)

        // Leading/trailing whitespace is trimmed before passing to BiometricPrompt.
        var paddedGet: Result<ByteArray>? = null
        store.get("acct-prompt", "  Verify Identity \n") { paddedGet = it }
        assertArrayEquals(secret, requireNotNull(paddedGet).getOrThrow())
        assertEquals("Verify Identity", biometric.lastPrompt)

        // Empty account fails invalidArgument at both AndroidSecureStore and SecureStoreChannelDispatch seams.
        val wipedBytes = "wipe-me".encodeToByteArray()
        var emptyPut: Result<Unit>? = null
        store.put("", wipedBytes, "whenUnlockedThisDeviceOnly") { emptyPut = it }
        assertEquals("invalidArgument", (requireNotNull(emptyPut).exceptionOrNull() as SecureStoreException).code)
        assertTrue(wipedBytes.all { it == 0.toByte() })

        var emptyGet: Result<ByteArray>? = null
        store.get("", "Prompt") { emptyGet = it }
        assertEquals("invalidArgument", (requireNotNull(emptyGet).exceptionOrNull() as SecureStoreException).code)

        var emptyDelete: Result<Unit>? = null
        store.delete("") { emptyDelete = it }
        assertEquals("invalidArgument", (requireNotNull(emptyDelete).exceptionOrNull() as SecureStoreException).code)

        val dispatch = SecureStoreChannelDispatch(store)
        fun dispatchSync(method: String, args: Map<String, Any?>?): DispatchResult {
            var res: DispatchResult? = null
            dispatch.dispatch(method, args) { res = it }
            return requireNotNull(res)
        }
        val channelBytes = "channel-wipe".encodeToByteArray()
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync("keychainPut", mapOf("account" to "", "bytes" to channelBytes, "policy" to "whenUnlockedThisDeviceOnly", "prompt" to "")),
        )
        assertTrue(channelBytes.all { it == 0.toByte() })
        val missingPromptChannelBytes = "channel-missing-prompt".encodeToByteArray()
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync("keychainPut", mapOf("account" to "acct-prompt", "bytes" to missingPromptChannelBytes, "policy" to "biometryCurrentSet")),
        )
        assertTrue(missingPromptChannelBytes.all { it == 0.toByte() })
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync("keychainGet", mapOf("account" to "", "prompt" to "Prompt")),
        )
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync("keychainGet", mapOf("account" to "acct-prompt")),
        )
        assertEquals(
            DispatchResult.Error("invalidArgument"),
            dispatchSync("keychainDelete", mapOf("account" to "")),
        )
    }

    @Test
    fun fastReadListingDoesNotBlockBehindSlowKeygenAndWritesSerializePerAlias() {
        val readPool = Executors.newFixedThreadPool(2)
        val writePool = Executors.newFixedThreadPool(2)
        val slowKeygenEntered = CountDownLatch(1)
        val releaseSlowKeygen = CountDownLatch(1)
        val activeWritesForSameAlias = java.util.concurrent.atomic.AtomicInteger(0)
        val maxConcurrentSameAlias = java.util.concurrent.atomic.AtomicInteger(0)
        val writeOrder = java.util.Collections.synchronizedList(mutableListOf<String>())

        val backend = object : KeyBackend by keyBackend {
            override fun getOrCreateRsaPublicKey(alias: String): PublicKey {
                if (alias.contains(sha256Hex("acct-slow-gen"))) {
                    slowKeygenEntered.countDown()
                    assertTrue(releaseSlowKeygen.await(5, TimeUnit.SECONDS))
                }
                return keyBackend.getOrCreateRsaPublicKey(alias)
            }

            override fun encryptWithSymmetricKey(
                alias: String,
                plaintext: ByteArray,
                aad: ByteArray?,
            ): SymmetricCiphertext {
                val concurrency = activeWritesForSameAlias.incrementAndGet()
                maxConcurrentSameAlias.updateAndGet { maxOf(it, concurrency) }
                try {
                    val label = plaintext.decodeToString()
                    writeOrder += label
                    if (label == "first-write") {
                        Thread.sleep(80)
                    }
                    return keyBackend.encryptWithSymmetricKey(alias, plaintext, aad)
                } finally {
                    activeWritesForSameAlias.decrementAndGet()
                }
            }
        }

        val concurrentStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = backend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = readPool,
            writeExecutor = writePool,
            mainDispatcher = { it() },
        )
        try {
            // Seed one valid entry so list() reads a real .dat file while keygen is blocked.
            val seedLatch = CountDownLatch(1)
            concurrentStore.put("acct-existing", "seed".encodeToByteArray(), "biometryCurrentSet", "Enroll") {
                seedLatch.countDown()
            }
            assertTrue(seedLatch.await(5, TimeUnit.SECONDS))

            val slowPutLatch = CountDownLatch(1)
            concurrentStore.put("acct-slow-gen", "slow".encodeToByteArray(), "biometryCurrentSet", "Enroll") {
                slowPutLatch.countDown()
            }
            assertTrue(slowKeygenEntered.await(5, TimeUnit.SECONDS))

            // Fast list() and biometricCapability() must complete immediately while keygen is blocked.
            val listLatch = CountDownLatch(1)
            var listed: List<String>? = null
            concurrentStore.list {
                listed = it.getOrNull()
                listLatch.countDown()
            }
            val capLatch = CountDownLatch(1)
            var cap: String? = null
            concurrentStore.biometricCapability {
                cap = it.getOrNull()
                capLatch.countDown()
            }
            assertTrue("list() must not block behind slow keygen", listLatch.await(2, TimeUnit.SECONDS))
            assertTrue("biometricCapability() must not block behind slow keygen", capLatch.await(2, TimeUnit.SECONDS))
            assertEquals(listOf("acct-existing"), listed)
            assertEquals("fingerprint", cap)

            releaseSlowKeygen.countDown()
            assertTrue(slowPutLatch.await(5, TimeUnit.SECONDS))

            // Per-alias write ordering on multi-threaded writePool: first-write completes before second-write starts.
            val w1 = CountDownLatch(1)
            val w2 = CountDownLatch(1)
            concurrentStore.put("acct-ordered", "first-write".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {
                w1.countDown()
            }
            concurrentStore.put("acct-ordered", "second-write".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {
                w2.countDown()
            }
            assertTrue(w1.await(5, TimeUnit.SECONDS))
            assertTrue(w2.await(5, TimeUnit.SECONDS))

            assertEquals(1, maxConcurrentSameAlias.get())
            assertEquals(listOf("first-write", "second-write"), writeOrder)
            var finalRead: Result<ByteArray>? = null
            val readLatch = CountDownLatch(1)
            concurrentStore.get("acct-ordered", "") {
                finalRead = it
                readLatch.countDown()
            }
            assertTrue(readLatch.await(5, TimeUnit.SECONDS))
            assertEquals("second-write", requireNotNull(finalRead).getOrThrow().decodeToString())
        } finally {
            releaseSlowKeygen.countDown()
            concurrentStore.close()
            assertTrue(readPool.isShutdown)
            assertTrue(writePool.isShutdown)
        }
    }

    @Test
    fun putWithBiometryCurrentSetCloseDuringAuthCancelsHandleWipesImmediatelyAndIgnoresLateSuccess() {
        val initialBio = "prior-bio-secret".encodeToByteArray()
        store.put("acct-close-put", initialBio.copyOf(), "biometryCurrentSet", "Enroll") {}

        val realExecutor = Executors.newSingleThreadExecutor()
        val pendingBio = FakeBiometricAuthenticator(deferCallback = true)
        val authStarted = CountDownLatch(1)
        val storeWithRealExecutor = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = object : BiometricAuthenticator {
                override fun capability(): String = pendingBio.capability()
                override fun authenticate(
                    prompt: String,
                    negativeButtonText: String,
                    cipher: Cipher,
                    callback: (BiometricAuthResult) -> Unit,
                ): BiometricAuthHandle {
                    val handle = pendingBio.authenticate(prompt, negativeButtonText, cipher, callback)
                    authStarted.countDown()
                    return handle
                }
            },
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = realExecutor,
            mainDispatcher = { block -> block() },
        )
        try {
            val replacement = "replacement-before-close".encodeToByteArray()
            val replacementCopy = replacement.copyOf()
            val results = mutableListOf<Result<Unit>>()
            storeWithRealExecutor.put("acct-close-put", replacement, "biometryCurrentSet", "Re-enroll") {
                results += it
            }
            assertTrue(authStarted.await(5, TimeUnit.SECONDS))
            assertTrue("Bytes must stay alive until auth ends", replacement.contentEquals(replacementCopy))

            storeWithRealExecutor.close()
            assertEquals(1, pendingBio.cancelCount)
            assertTrue("Bytes must wipe immediately on close even before callback", replacement.all { it == 0.toByte() })

            // Late success/failure after close must not write or double-settle.
            pendingBio.deliverDeferredSuccess()
            pendingBio.deliverDeferredFailure("failed")
            assertEquals(1, results.size)
            assertEquals("cancelled", (results.single().exceptionOrNull() as SecureStoreException).code)

            var readBack: Result<ByteArray>? = null
            store.get("acct-close-put", "Verify") { readBack = it }
            assertArrayEquals(initialBio, requireNotNull(readBack).getOrThrow())
        } finally {
            realExecutor.shutdownNow()
        }

        // Background close with queued mainDispatcher cancels handle on main thread and wipes immediately.
        val queuedMain = ArrayDeque<Runnable>()
        val cancelThreads = mutableListOf<String>()
        val mainExecutor = Executors.newSingleThreadExecutor { Thread(it, "synthetic-put-main") }
        val deferredBio = FakeBiometricAuthenticator(
            deferCallback = true,
            onCancel = { cancelThreads += Thread.currentThread().name },
        )
        val queuedStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = deferredBio,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { it.run() },
            mainDispatcher = { block -> queuedMain.addLast(Runnable(block)) },
        )
        try {
            val freshBytes = "fresh-queued-close".encodeToByteArray()
            val putResults = mutableListOf<Result<Unit>>()
            queuedStore.put("acct-close-fresh", freshBytes, "biometryCurrentSet", "Enroll") { putResults += it }
            assertEquals(1, queuedMain.size)
            queuedMain.removeFirst().run()
            assertEquals(1, deferredBio.authCallCount)

            val closeLatch = CountDownLatch(1)
            Thread {
                queuedStore.close()
                closeLatch.countDown()
            }.start()
            assertTrue(closeLatch.await(5, TimeUnit.SECONDS))
            assertTrue("Bytes must wipe immediately when close() runs", freshBytes.all { it == 0.toByte() })
            assertTrue(cancelThreads.isEmpty())

            val drained = CountDownLatch(1)
            mainExecutor.execute {
                while (queuedMain.isNotEmpty()) queuedMain.removeFirst().run()
                drained.countDown()
            }
            assertTrue(drained.await(5, TimeUnit.SECONDS))
            assertEquals(listOf("synthetic-put-main"), cancelThreads)
            assertEquals(1, putResults.size)
            assertEquals("cancelled", (putResults.single().exceptionOrNull() as SecureStoreException).code)

            deferredBio.deliverDeferredSuccess()
            var missingGet: Result<ByteArray>? = null
            store.get("acct-close-fresh", "Verify") { missingGet = it }
            assertEquals("notFound", (requireNotNull(missingGet).exceptionOrNull() as SecureStoreException).code)
        } finally {
            mainExecutor.shutdownNow()
        }

        // Close before queued main launch runs wipes immediately and skips biometric prompt.
        val preLaunchQueue = ArrayDeque<Runnable>()
        val preLaunchBio = FakeBiometricAuthenticator()
        val preLaunchStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = preLaunchBio,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { it.run() },
            mainDispatcher = { block -> preLaunchQueue.addLast(Runnable(block)) },
        )
        val preLaunchBytes = "pre-launch-close".encodeToByteArray()
        val preLaunchResults = mutableListOf<Result<Unit>>()
        preLaunchStore.put("acct-pre-launch", preLaunchBytes, "biometryCurrentSet", "Enroll") {
            preLaunchResults += it
        }
        preLaunchStore.close()
        assertTrue(preLaunchBytes.all { it == 0.toByte() })
        while (preLaunchQueue.isNotEmpty()) preLaunchQueue.removeFirst().run()
        assertEquals(0, preLaunchBio.authCallCount)
        assertEquals("cancelled", (preLaunchResults.single().exceptionOrNull() as SecureStoreException).code)
    }

    @Test
    fun putWithBiometryCurrentSetPostAuthExecutorRejectionWipesBytesAndFailsWithoutWriting() {
        var submitCount = 0
        val pendingBio = FakeBiometricAuthenticator(deferCallback = true)
        val rejectingPostAuthStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = pendingBio,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { runnable ->
                submitCount += 1
                if (submitCount >= 2) {
                    throw RejectedExecutionException("shutting-down")
                }
                runnable.run()
            },
            mainDispatcher = { block -> block() },
        )
        val secret = "post-auth-rej-put".encodeToByteArray()
        val results = mutableListOf<Result<Unit>>()
        rejectingPostAuthStore.put("acct-put-post-rej", secret, "biometryCurrentSet", "Enroll") { results += it }
        assertTrue(results.isEmpty())
        pendingBio.deliverDeferredSuccess()

        assertEquals(1, results.size)
        assertEquals("failed", (results.single().exceptionOrNull() as SecureStoreException).code)
        assertTrue(secret.all { it == 0.toByte() })

        var listResult: Result<List<String>>? = null
        store.list { listResult = it }
        assertEquals(emptyList<String>(), requireNotNull(listResult).getOrThrow())
    }

    @Test
    fun putWithBiometryCurrentSetPolicyTransitionDeletesDeviceAliasOnlyAfterPublication() {
        val devSecret = "device-bound-initial".encodeToByteArray()
        store.put("acct-trans", devSecret.copyOf(), "whenUnlockedThisDeviceOnly", "") {}
        val devAlias = "keelune.v1.dev." + sha256Hex("acct-trans")

        val failingStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = keyBackend,
            biometricAuthenticator = biometric,
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = Executor { it.run() },
            mainDispatcher = { it() },
            atomicMover = { _, _ ->
                throw java.nio.file.AtomicMoveNotSupportedException("src", "dst", "unsupported")
            },
        )
        var failedPut: Result<Unit>? = null
        failingStore.put("acct-trans", "bio-fail-pub".encodeToByteArray(), "biometryCurrentSet", "Upgrade") {
            failedPut = it
        }
        assertEquals("failed", (requireNotNull(failedPut).exceptionOrNull() as SecureStoreException).code)
        assertFalse(keyBackend.deletedAliases.contains(devAlias))

        var devRead: Result<ByteArray>? = null
        store.get("acct-trans", "") { devRead = it }
        assertArrayEquals(devSecret, requireNotNull(devRead).getOrThrow())

        val bioSecret = "bio-upgraded".encodeToByteArray()
        var okPut: Result<Unit>? = null
        store.put("acct-trans", bioSecret.copyOf(), "biometryCurrentSet", "Upgrade") { okPut = it }
        assertTrue(requireNotNull(okPut).isSuccess)
        assertTrue(keyBackend.deletedAliases.contains(devAlias))

        var bioRead: Result<ByteArray>? = null
        store.get("acct-trans", "Verify") { bioRead = it }
        assertArrayEquals(bioSecret, requireNotNull(bioRead).getOrThrow())
    }

    @Test
    fun putWithBiometryCurrentSetDoesNotHoldLockAcrossUiWaitAndSerializesFinalWrite() {
        val readPool = Executors.newFixedThreadPool(2)
        val writePool = Executors.newFixedThreadPool(2)
        val pendingBio = FakeBiometricAuthenticator(deferCallback = true)
        val authStarted = CountDownLatch(1)
        val devWriteEntered = CountDownLatch(1)
        val releaseDevWrite = CountDownLatch(1)
        val writeEvents = java.util.Collections.synchronizedList(mutableListOf<String>())

        val wrappedBackend = object : KeyBackend by keyBackend {
            override fun encryptWithSymmetricKey(
                alias: String,
                plaintext: ByteArray,
                aad: ByteArray?,
            ): SymmetricCiphertext {
                if (alias.contains(sha256Hex("acct-ui-lock"))) {
                    writeEvents += "dev-start"
                    devWriteEntered.countDown()
                    assertTrue(releaseDevWrite.await(5, TimeUnit.SECONDS))
                    writeEvents += "dev-end"
                }
                return keyBackend.encryptWithSymmetricKey(alias, plaintext, aad)
            }
        }
        val concurrentStore = AndroidSecureStore(
            storageRootProvider = { tempRoot },
            keyBackend = wrappedBackend,
            biometricAuthenticator = object : BiometricAuthenticator {
                override fun capability(): String = pendingBio.capability()
                override fun authenticate(
                    prompt: String,
                    negativeButtonText: String,
                    cipher: Cipher,
                    callback: (BiometricAuthResult) -> Unit,
                ): BiometricAuthHandle {
                    val handle = pendingBio.authenticate(prompt, negativeButtonText, cipher, callback)
                    authStarted.countDown()
                    return handle
                }
            },
            negativeButtonText = "Synthetic Cancel",
            workerExecutor = readPool,
            writeExecutor = writePool,
            mainDispatcher = { it() },
            atomicMover = { src, dst ->
                if (dst.fileName.toString().startsWith(sha256Hex("acct-ui-lock"))) {
                    val existing = if (java.nio.file.Files.exists(dst)) {
                        KlssEnvelopeCodec.decode(dst.toFile()).policy
                    } else {
                        "none"
                    }
                    writeEvents += "move-from-$existing"
                }
                SecureStoreDefaults.atomicMover()(src, dst)
            },
        )
        try {
            val bioDone = CountDownLatch(1)
            concurrentStore.put("acct-ui-lock", "bio-secret".encodeToByteArray(), "biometryCurrentSet", "Enroll") {
                bioDone.countDown()
            }
            assertTrue(authStarted.await(5, TimeUnit.SECONDS))

            // While biometric UI wait is pending, reads and same-alias writes are NOT blocked behind UI wait.
            val devDone = CountDownLatch(1)
            concurrentStore.put("acct-ui-lock", "dev-secret".encodeToByteArray(), "whenUnlockedThisDeviceOnly", "") {
                devDone.countDown()
            }
            assertTrue("Alias lock must not be held across UI wait", devWriteEntered.await(2, TimeUnit.SECONDS))

            // Now deliver biometric auth success while dev write holds the alias lane on writePool:
            // final biometric seal/write must serialize behind dev write via aliasKey, not run on readPool!
            pendingBio.deliverDeferredSuccess()
            Thread.sleep(60)
            assertEquals(listOf("dev-start"), writeEvents)

            releaseDevWrite.countDown()
            assertTrue(devDone.await(5, TimeUnit.SECONDS))
            assertTrue(bioDone.await(5, TimeUnit.SECONDS))
            assertEquals(listOf("dev-start", "dev-end", "move-from-none", "move-from-whenUnlockedThisDeviceOnly"), writeEvents)
        } finally {
            releaseDevWrite.countDown()
            concurrentStore.close()
        }
    }

    private fun encodeTestAad(version: Int, account: String, policy: String): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        java.io.DataOutputStream(out).use { dos ->
            dos.write(byteArrayOf(0x4B, 0x4C, 0x53, 0x53))
            dos.writeByte(version)
            for (chunk in listOf(account.toByteArray(Charsets.UTF_8), policy.toByteArray(Charsets.UTF_8))) {
                dos.writeInt(chunk.size)
                dos.write(chunk)
            }
        }
        return out.toByteArray()
    }

    private data class TestEnvelopeParts(
        val iv: ByteArray,
        val wrappedKey: ByteArray,
        val ciphertext: ByteArray,
    )

    private fun decodeTestEnvelopeParts(raw: ByteArray): TestEnvelopeParts {
        val dis = java.io.DataInputStream(java.io.ByteArrayInputStream(raw))
        dis.skipBytes(5)
        fun readChunk(): ByteArray {
            val len = dis.readInt()
            return ByteArray(len).also { dis.readFully(it) }
        }
        readChunk()
        readChunk()
        return TestEnvelopeParts(iv = readChunk(), wrappedKey = readChunk(), ciphertext = readChunk())
    }

    private fun encodeTestEnvelope(
        version: Int,
        account: String,
        policy: String,
        iv: ByteArray,
        wrappedKey: ByteArray,
        ciphertext: ByteArray,
    ): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        java.io.DataOutputStream(out).use { dos ->
            dos.write(byteArrayOf(0x4B, 0x4C, 0x53, 0x53))
            dos.writeByte(version)
            for (chunk in listOf(
                account.toByteArray(Charsets.UTF_8),
                policy.toByteArray(Charsets.UTF_8),
                iv,
                wrappedKey,
                ciphertext,
            )) {
                dos.writeInt(chunk.size)
                dos.write(chunk)
            }
        }
        return out.toByteArray()
    }

    private fun sha256Hex(value: String): String {
        val digest = java.security.MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    private class FakeKeyBackend : KeyBackend {
        private val rsaKeys = mutableMapOf<String, KeyPair>()
        private val aesKeys = mutableMapOf<String, SecretKey>()
        private val invalidatedAliases = mutableSetOf<String>()
        val deletedAliases = mutableListOf<String>()
        var rsaDecryptInitCalls = 0
        var symmetricDecryptCalls = 0
        var requireDeviceAuthForSymmetric = false
        var nextRsaGenerateException: Throwable? = null
        var nextRsaDecryptException: Throwable? = null
        var nextSymmetricEncryptException: Throwable? = null
        var nextSymmetricDecryptException: Throwable? = null

        fun invalidateAllRsaKeys() {
            invalidatedAliases.addAll(rsaKeys.keys)
        }

        override fun getOrCreateRsaPublicKey(alias: String): PublicKey {
            nextRsaGenerateException?.let { throw it }
            if (alias in invalidatedAliases) {
                throw KeyPermanentlyInvalidatedException()
            }
            rsaKeys[alias]?.let { return it.public }
            val generator = KeyPairGenerator.getInstance("RSA")
            generator.initialize(2048)
            val pair = generator.generateKeyPair()
            rsaKeys[alias] = pair
            return pair.public
        }

        override fun createRsaDecryptCipher(alias: String): Cipher {
            rsaDecryptInitCalls += 1
            nextRsaDecryptException?.let { throw it }
            if (alias in invalidatedAliases) {
                throw KeyPermanentlyInvalidatedException()
            }
            val pair = rsaKeys[alias] ?: throw KeyMissingException()
            val cipher = Cipher.getInstance(AndroidKeyStoreBackend.RSA_OAEP_TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, pair.private, AndroidKeyStoreBackend.rsaOaepSpec())
            return cipher
        }

        override fun encryptWithSymmetricKey(
            alias: String,
            plaintext: ByteArray,
            aad: ByteArray?,
        ): SymmetricCiphertext {
            nextSymmetricEncryptException?.let { throw it }
            val key = aesKeys.getOrPut(alias) {
                KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
            }
            val cipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            if (aad != null && aad.isNotEmpty()) {
                cipher.updateAAD(aad)
            }
            return SymmetricCiphertext(iv = cipher.iv, ciphertext = cipher.doFinal(plaintext))
        }

        override fun decryptWithSymmetricKey(
            alias: String,
            iv: ByteArray,
            ciphertext: ByteArray,
            aad: ByteArray?,
        ): ByteArray {
            symmetricDecryptCalls += 1
            nextSymmetricDecryptException?.let { throw it }
            if (requireDeviceAuthForSymmetric) {
                throw UserNotAuthenticatedException()
            }
            val key = aesKeys[alias] ?: throw KeyMissingException()
            val cipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            if (aad != null && aad.isNotEmpty()) {
                cipher.updateAAD(aad)
            }
            return cipher.doFinal(ciphertext)
        }

        override fun deleteKey(alias: String) {
            rsaKeys.remove(alias)
            aesKeys.remove(alias)
            invalidatedAliases.remove(alias)
            deletedAliases.add(alias)
        }
    }

    private sealed interface FakeAuthOutcome {
        data object Succeed : FakeAuthOutcome
        data class Fail(
            val code: String,
            val systemError: Map<String, Any>? = null,
        ) : FakeAuthOutcome
        data object Defer : FakeAuthOutcome
    }

    private class FakeBiometricAuthenticator(
        private val deferCallback: Boolean = false,
        private val onCancel: () -> Unit = {},
    ) : BiometricAuthenticator {
        var capabilityResult = "fingerprint"
        var nextCapabilityException: Throwable? = null
        var authCallCount = 0
        var cancelCount = 0
        var lastPrompt: String? = null
        var lastNegativeButtonText: String? = null
        var lastCipher: Cipher? = null
        var nextFailureCode: String? = null
        var nextFailureSystemError: Map<String, Any>? = null
        private val queuedOutcomes = ArrayDeque<FakeAuthOutcome>()
        private var pendingCipher: Cipher? = null
        private var pendingCallback: ((BiometricAuthResult) -> Unit)? = null

        fun enqueueSuccess() {
            queuedOutcomes.addLast(FakeAuthOutcome.Succeed)
        }

        fun enqueueFailure(code: String, systemError: Map<String, Any>? = null) {
            queuedOutcomes.addLast(FakeAuthOutcome.Fail(code, systemError))
        }

        fun enqueueDeferred() {
            queuedOutcomes.addLast(FakeAuthOutcome.Defer)
        }

        override fun capability(): String {
            nextCapabilityException?.let { throw it }
            return capabilityResult
        }

        override fun authenticate(
            prompt: String,
            negativeButtonText: String,
            cipher: Cipher,
            callback: (BiometricAuthResult) -> Unit,
        ): BiometricAuthHandle {
            authCallCount += 1
            lastPrompt = prompt
            lastNegativeButtonText = negativeButtonText
            lastCipher = cipher
            val step = queuedOutcomes.removeFirstOrNull()
            val isDeferred = when (step) {
                is FakeAuthOutcome.Defer -> true
                is FakeAuthOutcome.Succeed, is FakeAuthOutcome.Fail -> false
                null -> deferCallback
            }
            if (isDeferred) {
                pendingCipher = cipher
                pendingCallback = callback
                return BiometricAuthHandle {
                    cancelCount += 1
                    onCancel()
                }
            }
            when (step) {
                is FakeAuthOutcome.Fail -> callback(BiometricAuthResult.Failed(step.code, step.systemError))
                is FakeAuthOutcome.Succeed -> callback(BiometricAuthResult.Succeeded(cipher))
                else -> {
                    val failure = nextFailureCode
                    val systemError = nextFailureSystemError
                    nextFailureCode = null
                    nextFailureSystemError = null
                    if (failure != null) {
                        callback(BiometricAuthResult.Failed(failure, systemError))
                    } else {
                        callback(BiometricAuthResult.Succeeded(cipher))
                    }
                }
            }
            return BiometricAuthHandle {
                cancelCount += 1
                onCancel()
            }
        }

        fun deliverDeferredSuccess() {
            val cb = pendingCallback ?: return
            val cipher = pendingCipher ?: return
            cb(BiometricAuthResult.Succeeded(cipher))
        }

        fun deliverDeferredFailure(code: String) {
            val cb = pendingCallback ?: return
            cb(BiometricAuthResult.Failed(code))
        }
    }
}
