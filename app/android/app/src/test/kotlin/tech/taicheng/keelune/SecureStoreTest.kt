package tech.taicheng.keelune

import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.UserNotAuthenticatedException
import androidx.biometric.BiometricPrompt
import java.io.File
import java.nio.file.Files
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.PublicKey
import java.util.concurrent.Executor
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
    fun putWithBiometryCurrentSetDoesNotPromptAndZeroizesInput() {
        val secret = "synthetic-secret-bytes".encodeToByteArray()
        val originalCopy = secret.copyOf()

        var putResult: Result<Unit>? = null
        store.put("acct-1", secret, "biometryCurrentSet") { putResult = it }

        assertTrue(putResult!!.isSuccess)
        assertEquals(0, biometric.authCallCount)
        assertTrue(secret.all { it == 0.toByte() })

        val storeDir = File(tempRoot, "secure_store")
        assertTrue(storeDir.isDirectory)
        assertEquals(1, storeDir.listFiles()?.size)
        assertFalse(originalCopy.contentEquals(secret))
    }

    @Test
    fun getWithBiometryCurrentSetAndEmptyPromptFailsUnavailableWithoutPrompting() {
        store.put("acct-empty-prompt", "payload".encodeToByteArray(), "biometryCurrentSet") {}

        var result: Result<ByteArray>? = null
        store.get("acct-empty-prompt", "") { result = it }

        val outcome = result!!
        assertTrue(outcome.isFailure)
        val err = outcome.exceptionOrNull() as SecureStoreException
        assertEquals("unavailable", err.code)
        assertEquals(0, biometric.authCallCount)
        assertEquals(0, keyBackend.rsaDecryptInitCalls)
    }

    @Test
    fun getWithBiometryCurrentSetPromptsAndDecryptsViaFakeCryptoObject() {
        val expected = "synthetic-biometric-data".encodeToByteArray()
        store.put("acct-bio", expected.copyOf(), "biometryCurrentSet") {}

        var result: Result<ByteArray>? = null
        store.get("acct-bio", "Verify identity") { result = it }

        assertEquals(1, biometric.authCallCount)
        assertEquals("Verify identity", biometric.lastPrompt)
        assertEquals("取消", biometric.lastNegativeButtonText)
        val outcome = result!!
        assertTrue(outcome.isSuccess)
        assertArrayEquals(expected, outcome.getOrThrow())
    }

    @Test
    fun getWithBiometryCurrentSetMapsBiometricFailures() {
        store.put("acct-fail", "payload".encodeToByteArray(), "biometryCurrentSet") {}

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
        store.put("acct-inv", "old-data".encodeToByteArray(), "biometryCurrentSet") {}
        keyBackend.invalidateAllRsaKeys()

        var getResult: Result<ByteArray>? = null
        store.get("acct-inv", "Prompt") { getResult = it }

        val outcome = getResult!!
        assertTrue(outcome.isFailure)
        assertEquals("notFound", (outcome.exceptionOrNull() as SecureStoreException).code)
        assertEquals(0, biometric.authCallCount)
        assertTrue(keyBackend.deletedAliases.any { it.contains(AndroidSecureStore.sha256Hex("acct-inv")) })

        var listResult: Result<List<String>>? = null
        store.list { listResult = it }
        assertEquals(emptyList<String>(), listResult!!.getOrThrow())

        // Re-enrollment after invalidation works cleanly.
        val replacement = "new-data".encodeToByteArray()
        var putResult: Result<Unit>? = null
        store.put("acct-inv", replacement.copyOf(), "biometryCurrentSet") { putResult = it }
        assertTrue(putResult!!.isSuccess)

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

        store.put("acct-dev", first.copyOf(), "whenUnlockedThisDeviceOnly") {}
        store.put("acct-dev", second.copyOf(), "whenUnlockedThisDeviceOnly") {}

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
        store.put("../tricky/a", "one".encodeToByteArray(), "biometryCurrentSet") {}
        store.put("beta", "two".encodeToByteArray(), "whenUnlockedThisDeviceOnly") {}
        File(File(tempRoot, "secure_store"), "leftover.dat.tmp").writeText("ignore")

        val decryptCallsBefore = keyBackend.rsaDecryptInitCalls + keyBackend.symmetricDecryptCalls
        var listResult: Result<List<String>>? = null
        store.list { listResult = it }

        assertEquals(0, biometric.authCallCount)
        assertEquals(decryptCallsBefore, keyBackend.rsaDecryptInitCalls + keyBackend.symmetricDecryptCalls)
        assertEquals(listOf("../tricky/a", "beta"), listResult!!.getOrThrow())
    }

    @Test
    fun deleteRemovesItemAndSucceedsWhenMissing() {
        store.put("acct-del", "data".encodeToByteArray(), "biometryCurrentSet") {}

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
    }

    private class FakeKeyBackend : KeyBackend {
        private val rsaKeys = mutableMapOf<String, KeyPair>()
        private val aesKeys = mutableMapOf<String, SecretKey>()
        private val invalidatedAliases = mutableSetOf<String>()
        val deletedAliases = mutableListOf<String>()
        var rsaDecryptInitCalls = 0
        var symmetricDecryptCalls = 0
        var requireDeviceAuthForSymmetric = false

        fun invalidateAllRsaKeys() {
            invalidatedAliases.addAll(rsaKeys.keys)
        }

        override fun getOrCreateRsaPublicKey(alias: String): PublicKey {
            invalidatedAliases.remove(alias)
            val generator = KeyPairGenerator.getInstance("RSA")
            generator.initialize(2048)
            val pair = generator.generateKeyPair()
            rsaKeys[alias] = pair
            return pair.public
        }

        override fun createRsaDecryptCipher(alias: String): Cipher {
            rsaDecryptInitCalls += 1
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
        ): SymmetricCiphertext {
            val key = aesKeys.getOrPut(alias) {
                KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
            }
            val cipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            return SymmetricCiphertext(iv = cipher.iv, ciphertext = cipher.doFinal(plaintext))
        }

        override fun decryptWithSymmetricKey(
            alias: String,
            iv: ByteArray,
            ciphertext: ByteArray,
        ): ByteArray {
            symmetricDecryptCalls += 1
            if (requireDeviceAuthForSymmetric) {
                throw UserNotAuthenticatedException()
            }
            val key = aesKeys[alias] ?: throw KeyMissingException()
            val cipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            return cipher.doFinal(ciphertext)
        }

        override fun deleteKey(alias: String) {
            rsaKeys.remove(alias)
            aesKeys.remove(alias)
            invalidatedAliases.remove(alias)
            deletedAliases.add(alias)
        }
    }

    private class FakeBiometricAuthenticator : BiometricAuthenticator {
        var capabilityResult = "fingerprint"
        var authCallCount = 0
        var lastPrompt: String? = null
        var lastNegativeButtonText: String? = null
        var nextFailureCode: String? = null

        override fun capability(): String = capabilityResult

        override fun authenticate(
            prompt: String,
            negativeButtonText: String,
            cipher: Cipher,
            callback: (BiometricAuthResult) -> Unit,
        ) {
            authCallCount += 1
            lastPrompt = prompt
            lastNegativeButtonText = negativeButtonText
            val failure = nextFailureCode
            nextFailureCode = null
            if (failure != null) {
                callback(BiometricAuthResult.Failed(failure))
            } else {
                callback(BiometricAuthResult.Succeeded(cipher))
            }
        }
    }
}
