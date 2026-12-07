package tech.taicheng.keelune

import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import android.system.ErrnoException
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.GeneralSecurityException
import java.security.InvalidAlgorithmParameterException
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.KeyStoreException
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.ProviderException
import java.security.PublicKey
import java.security.SecureRandom
import java.security.spec.MGF1ParameterSpec
import java.util.UUID
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource
import javax.crypto.spec.SecretKeySpec

internal class SecureStoreException(
    val code: String,
    val systemError: Map<String, Any>? = null,
) : RuntimeException(code)

internal interface SecureStorePort {
    fun put(account: String, bytes: ByteArray, policy: String, callback: (Result<Unit>) -> Unit)
    fun get(account: String, prompt: String, callback: (Result<ByteArray>) -> Unit)
    fun delete(account: String, callback: (Result<Unit>) -> Unit)
    fun list(callback: (Result<List<String>>) -> Unit)
    fun biometricCapability(callback: (Result<String>) -> Unit)
}

internal class KeyMissingException : GeneralSecurityException("key missing")

internal data class SymmetricCiphertext(
    val iv: ByteArray,
    val ciphertext: ByteArray,
)

internal interface KeyBackend {
    fun getOrCreateRsaPublicKey(alias: String): PublicKey
    fun createRsaDecryptCipher(alias: String): Cipher
    fun encryptWithSymmetricKey(alias: String, plaintext: ByteArray): SymmetricCiphertext
    fun decryptWithSymmetricKey(alias: String, iv: ByteArray, ciphertext: ByteArray): ByteArray
    fun deleteKey(alias: String)
}

internal sealed interface BiometricAuthResult {
    data class Succeeded(val cipher: Cipher) : BiometricAuthResult
    data class Failed(
        val code: String,
        val systemError: Map<String, Any>? = null,
    ) : BiometricAuthResult
}

internal interface BiometricAuthenticator {
    fun capability(): String
    fun authenticate(
        prompt: String,
        negativeButtonText: String,
        cipher: Cipher,
        callback: (BiometricAuthResult) -> Unit,
    )
}

internal class AndroidKeyStoreBackend : KeyBackend {
    private fun loadKeyStore(): KeyStore =
        KeyStore.getInstance(ANDROID_KEY_STORE).apply { load(null) }

    override fun getOrCreateRsaPublicKey(alias: String): PublicKey {
        val generator = KeyPairGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_RSA,
            ANDROID_KEY_STORE,
        )
        val spec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setKeySize(RSA_KEY_BITS)
            .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA1)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
            .setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            .build()
        generator.initialize(spec)
        return generator.generateKeyPair().public
    }

    override fun createRsaDecryptCipher(alias: String): Cipher {
        val keyStore = loadKeyStore()
        val privateKey = keyStore.getKey(alias, null) as? PrivateKey
            ?: throw KeyMissingException()
        val cipher = Cipher.getInstance(RSA_OAEP_TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, privateKey, rsaOaepSpec())
        return cipher
    }

    override fun encryptWithSymmetricKey(
        alias: String,
        plaintext: ByteArray,
    ): SymmetricCiphertext {
        val keyStore = loadKeyStore()
        val existingKey = keyStore.getKey(alias, null) as? SecretKey
        val secretKey = existingKey ?: generateDeviceBoundAesKey(alias)
        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey)
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        return SymmetricCiphertext(iv = iv, ciphertext = ciphertext)
    }

    override fun decryptWithSymmetricKey(
        alias: String,
        iv: ByteArray,
        ciphertext: ByteArray,
    ): ByteArray {
        val keyStore = loadKeyStore()
        val secretKey = keyStore.getKey(alias, null) as? SecretKey
            ?: throw KeyMissingException()
        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
        return cipher.doFinal(ciphertext)
    }

    override fun deleteKey(alias: String) {
        val keyStore = loadKeyStore()
        if (keyStore.containsAlias(alias)) {
            keyStore.deleteEntry(alias)
        }
    }

    private fun generateDeviceBoundAesKey(alias: String): SecretKey {
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            ANDROID_KEY_STORE,
        )
        val spec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setKeySize(AES_KEY_BITS)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setUnlockedDeviceRequired(true)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    companion object {
        private const val ANDROID_KEY_STORE = "AndroidKeyStore"
        private const val RSA_KEY_BITS = 2048
        private const val AES_KEY_BITS = 256
        private const val GCM_TAG_BITS = 128
        internal const val RSA_OAEP_TRANSFORMATION = "RSA/ECB/OAEPWithSHA-256AndMGF1Padding"
        internal const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"

        internal fun rsaOaepSpec(): OAEPParameterSpec =
            OAEPParameterSpec(
                "SHA-256",
                "MGF1",
                MGF1ParameterSpec.SHA1,
                PSource.PSpecified.DEFAULT,
            )
    }
}

internal class AndroidBiometricAuthenticator(
    private val activity: FragmentActivity,
) : BiometricAuthenticator {
    override fun capability(): String {
        val manager = BiometricManager.from(activity)
        val status = manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        if (status != BiometricManager.BIOMETRIC_SUCCESS) {
            return "unavailable"
        }
        val pm = activity.packageManager
        val hasFingerprint = pm.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        val hasFace = pm.hasSystemFeature(PackageManager.FEATURE_FACE)
        return mapCapabilityFeatures(hasFingerprint = hasFingerprint, hasFace = hasFace)
    }

    override fun authenticate(
        prompt: String,
        negativeButtonText: String,
        cipher: Cipher,
        callback: (BiometricAuthResult) -> Unit,
    ) {
        val completed = AtomicBoolean(false)
        val executor = ContextCompat.getMainExecutor(activity)
        val promptCallback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                if (!completed.compareAndSet(false, true)) return
                val authedCipher = result.cryptoObject?.cipher
                if (authedCipher != null) {
                    callback(BiometricAuthResult.Succeeded(authedCipher))
                } else {
                    callback(BiometricAuthResult.Failed("failed"))
                }
            }

            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                if (!completed.compareAndSet(false, true)) return
                callback(BiometricAuthResult.Failed(mapBiometricError(errorCode)))
            }
        }
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(prompt)
            .setNegativeButtonText(negativeButtonText)
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .build()
        val biometricPrompt = BiometricPrompt(activity, executor, promptCallback)
        biometricPrompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
    }

    companion object {
        internal fun mapCapabilityFeatures(
            hasFingerprint: Boolean,
            hasFace: Boolean,
        ): String = when {
            hasFingerprint && !hasFace -> "fingerprint"
            hasFace && !hasFingerprint -> "faceId"
            else -> "other"
        }

        internal fun mapBiometricError(errorCode: Int): String = when (errorCode) {
            BiometricPrompt.ERROR_USER_CANCELED,
            BiometricPrompt.ERROR_NEGATIVE_BUTTON,
            BiometricPrompt.ERROR_CANCELED -> "cancelled"
            BiometricPrompt.ERROR_HW_UNAVAILABLE,
            BiometricPrompt.ERROR_NO_BIOMETRICS,
            BiometricPrompt.ERROR_HW_NOT_PRESENT,
            BiometricPrompt.ERROR_LOCKOUT,
            BiometricPrompt.ERROR_LOCKOUT_PERMANENT,
            BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL,
            BiometricPrompt.ERROR_SECURITY_UPDATE_REQUIRED -> "unavailable"
            else -> "failed"
        }
    }
}

internal class AndroidSecureStore internal constructor(
    private val storageRootProvider: () -> File,
    private val keyBackend: KeyBackend,
    private val biometricAuthenticator: BiometricAuthenticator,
    private val workerExecutor: Executor = Executors.newSingleThreadExecutor(),
    private val mainDispatcher: (() -> Unit) -> Unit = defaultMainDispatcher(),
    private val random: SecureRandom = SecureRandom(),
) : SecureStorePort {
    constructor(
        activity: FragmentActivity,
        supportDirProvider: () -> File,
    ) : this(
        storageRootProvider = supportDirProvider,
        keyBackend = AndroidKeyStoreBackend(),
        biometricAuthenticator = AndroidBiometricAuthenticator(activity),
    )

    override fun put(
        account: String,
        bytes: ByteArray,
        policy: String,
        callback: (Result<Unit>) -> Unit,
    ) {
        workerExecutor.execute {
            val result = try {
                putSync(account, bytes, policy)
                Result.success(Unit)
            } catch (t: SecureStoreException) {
                Result.failure(t)
            } catch (t: Throwable) {
                Result.failure(mapUnexpectedFailure(t))
            } finally {
                bytes.fill(0)
            }
            deliver(callback, result)
        }
    }

    private fun putSync(account: String, bytes: ByteArray, policy: String) {
        when (policy) {
            POLICY_BIOMETRY_CURRENT_SET -> {
                val alias = bioAlias(account)
                val publicKey = try {
                    keyBackend.getOrCreateRsaPublicKey(alias)
                } catch (e: InvalidAlgorithmParameterException) {
                    throw SecureStoreException("unavailable")
                } catch (e: ProviderException) {
                    throw SecureStoreException("unavailable")
                } catch (e: KeyStoreException) {
                    throw SecureStoreException("unavailable")
                }
                val dek = ByteArray(AES_KEY_BYTES)
                val iv = ByteArray(GCM_IV_BYTES)
                try {
                    random.nextBytes(dek)
                    random.nextBytes(iv)
                    val aesCipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
                    aesCipher.init(
                        Cipher.ENCRYPT_MODE,
                        SecretKeySpec(dek, "AES"),
                        GCMParameterSpec(GCM_TAG_BITS, iv),
                    )
                    val ciphertext = aesCipher.doFinal(bytes)
                    val rsaCipher = Cipher.getInstance(AndroidKeyStoreBackend.RSA_OAEP_TRANSFORMATION)
                    rsaCipher.init(
                        Cipher.ENCRYPT_MODE,
                        publicKey,
                        AndroidKeyStoreBackend.rsaOaepSpec(),
                    )
                    val wrappedKey = rsaCipher.doFinal(dek)
                    val encoded = encodeEnvelope(
                        Envelope(
                            account = account,
                            policy = policy,
                            iv = iv,
                            wrappedKey = wrappedKey,
                            ciphertext = ciphertext,
                        ),
                    )
                    writeAtomically(envelopeFile(account), encoded)
                } finally {
                    dek.fill(0)
                }
                runCatching { keyBackend.deleteKey(deviceAlias(account)) }
            }
            POLICY_DEVICE_BOUND -> {
                val alias = deviceAlias(account)
                val encrypted = try {
                    keyBackend.encryptWithSymmetricKey(alias, bytes)
                } catch (e: UserNotAuthenticatedException) {
                    throw SecureStoreException("unavailable")
                } catch (e: InvalidAlgorithmParameterException) {
                    throw SecureStoreException("unavailable")
                } catch (e: ProviderException) {
                    throw SecureStoreException("unavailable")
                } catch (e: KeyStoreException) {
                    throw SecureStoreException("unavailable")
                }
                val encoded = encodeEnvelope(
                    Envelope(
                        account = account,
                        policy = policy,
                        iv = encrypted.iv,
                        wrappedKey = ByteArray(0),
                        ciphertext = encrypted.ciphertext,
                    ),
                )
                writeAtomically(envelopeFile(account), encoded)
                runCatching { keyBackend.deleteKey(bioAlias(account)) }
            }
            else -> throw SecureStoreException("unavailable")
        }
    }

    override fun get(
        account: String,
        prompt: String,
        callback: (Result<ByteArray>) -> Unit,
    ) {
        workerExecutor.execute {
            try {
                val file = envelopeFile(account)
                if (!file.isFile) {
                    deliver(callback, Result.failure(SecureStoreException("notFound")))
                    return@execute
                }
                val envelope = decodeEnvelope(file)
                if (envelope.account != account) {
                    deliver(callback, Result.failure(SecureStoreException("notFound")))
                    return@execute
                }
                when (envelope.policy) {
                    POLICY_BIOMETRY_CURRENT_SET -> {
                        if (prompt.isEmpty()) {
                            deliver(callback, Result.failure(SecureStoreException("unavailable")))
                            return@execute
                        }
                        val alias = bioAlias(account)
                        val cipher = try {
                            keyBackend.createRsaDecryptCipher(alias)
                        } catch (_: KeyPermanentlyInvalidatedException) {
                            purgeAccount(account, file)
                            deliver(callback, Result.failure(SecureStoreException("notFound")))
                            return@execute
                        } catch (_: KeyMissingException) {
                            file.delete()
                            deliver(callback, Result.failure(SecureStoreException("notFound")))
                            return@execute
                        }
                        mainDispatcher {
                            biometricAuthenticator.authenticate(
                                prompt = prompt,
                                negativeButtonText = NEGATIVE_BUTTON_TEXT,
                                cipher = cipher,
                            ) { authResult ->
                                when (authResult) {
                                    is BiometricAuthResult.Failed -> {
                                        deliver(
                                            callback,
                                            Result.failure(
                                                SecureStoreException(
                                                    code = authResult.code,
                                                    systemError = authResult.systemError,
                                                ),
                                            ),
                                        )
                                    }
                                    is BiometricAuthResult.Succeeded -> {
                                        workerExecutor.execute {
                                            val decryptResult = decryptBiometricEnvelope(
                                                envelope = envelope,
                                                rsaCipher = authResult.cipher,
                                            )
                                            deliver(callback, decryptResult)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    POLICY_DEVICE_BOUND -> {
                        val alias = deviceAlias(account)
                        val plaintext = try {
                            keyBackend.decryptWithSymmetricKey(
                                alias = alias,
                                iv = envelope.iv,
                                ciphertext = envelope.ciphertext,
                            )
                        } catch (_: KeyPermanentlyInvalidatedException) {
                            purgeAccount(account, file)
                            deliver(callback, Result.failure(SecureStoreException("notFound")))
                            return@execute
                        } catch (_: KeyMissingException) {
                            file.delete()
                            deliver(callback, Result.failure(SecureStoreException("notFound")))
                            return@execute
                        } catch (_: UserNotAuthenticatedException) {
                            deliver(callback, Result.failure(SecureStoreException("unavailable")))
                            return@execute
                        }
                        deliver(callback, Result.success(plaintext))
                    }
                    else -> {
                        deliver(callback, Result.failure(SecureStoreException("unavailable")))
                    }
                }
            } catch (t: SecureStoreException) {
                deliver(callback, Result.failure(t))
            } catch (t: Throwable) {
                deliver(callback, Result.failure(mapUnexpectedFailure(t)))
            }
        }
    }

    private fun decryptBiometricEnvelope(
        envelope: Envelope,
        rsaCipher: Cipher,
    ): Result<ByteArray> {
        var dek: ByteArray? = null
        return try {
            dek = rsaCipher.doFinal(envelope.wrappedKey)
            val aesCipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
            aesCipher.init(
                Cipher.DECRYPT_MODE,
                SecretKeySpec(dek, "AES"),
                GCMParameterSpec(GCM_TAG_BITS, envelope.iv),
            )
            Result.success(aesCipher.doFinal(envelope.ciphertext))
        } catch (t: SecureStoreException) {
            Result.failure(t)
        } catch (t: Throwable) {
            Result.failure(mapUnexpectedFailure(t))
        } finally {
            dek?.fill(0)
        }
    }

    override fun delete(account: String, callback: (Result<Unit>) -> Unit) {
        workerExecutor.execute {
            val result = try {
                purgeAccount(account, envelopeFile(account))
                Result.success(Unit)
            } catch (t: SecureStoreException) {
                Result.failure(t)
            } catch (t: Throwable) {
                Result.failure(mapUnexpectedFailure(t))
            }
            deliver(callback, result)
        }
    }

    override fun list(callback: (Result<List<String>>) -> Unit) {
        workerExecutor.execute {
            val result = try {
                val dir = storeDir()
                if (!dir.exists() || !dir.isDirectory) {
                    Result.success(emptyList())
                } else {
                    val files = dir.listFiles { file ->
                        file.isFile && file.name.endsWith(ENVELOPE_EXTENSION)
                    } ?: emptyArray()
                    val accounts = files.mapNotNull { file ->
                        runCatching { readAccountHeader(file) }.getOrNull()
                    }.sorted()
                    Result.success(accounts)
                }
            } catch (t: Throwable) {
                Result.failure(mapUnexpectedFailure(t))
            }
            deliver(callback, result)
        }
    }

    override fun biometricCapability(callback: (Result<String>) -> Unit) {
        val result = try {
            Result.success(biometricAuthenticator.capability())
        } catch (t: Throwable) {
            Result.success("unavailable")
        }
        deliver(callback, result)
    }

    private fun purgeAccount(account: String, file: File) {
        var failure: Throwable? = null
        for (alias in listOf(bioAlias(account), deviceAlias(account))) {
            try {
                keyBackend.deleteKey(alias)
            } catch (t: Throwable) {
                if (failure == null) failure = t
            }
        }
        if (file.exists() && !file.delete()) {
            if (failure == null) {
                failure = IOException("failed to remove envelope file")
            }
        }
        if (failure != null) {
            throw mapUnexpectedFailure(failure)
        }
    }

    private fun <T> deliver(callback: (Result<T>) -> Unit, result: Result<T>) {
        mainDispatcher { callback(result) }
    }

    private fun storeDir(): File = File(storageRootProvider(), STORE_SUBDIR)

    private fun envelopeFile(account: String): File =
        File(storeDir(), sha256Hex(account) + ENVELOPE_EXTENSION)

    private fun bioAlias(account: String): String =
        "$KEY_PREFIX_BIO${sha256Hex(account)}"

    private fun deviceAlias(account: String): String =
        "$KEY_PREFIX_DEV${sha256Hex(account)}"

    private fun mapUnexpectedFailure(t: Throwable): SecureStoreException {
        val errno = findErrno(t)
        val systemError = errno?.let { mapOf("domain" to "posix", "code" to it) }
        return SecureStoreException(code = "failed", systemError = systemError)
    }

    private fun findErrno(t: Throwable?): Int? {
        var current = t
        while (current != null) {
            if (current is ErrnoException) {
                return current.errno
            }
            current = current.cause
        }
        return null
    }

    private data class Envelope(
        val account: String,
        val policy: String,
        val iv: ByteArray,
        val wrappedKey: ByteArray,
        val ciphertext: ByteArray,
    )

    private fun encodeEnvelope(envelope: Envelope): ByteArray {
        val accountBytes = envelope.account.toByteArray(Charsets.UTF_8)
        val policyBytes = envelope.policy.toByteArray(Charsets.UTF_8)
        val out = ByteArrayOutputStream()
        DataOutputStream(out).use { dos ->
            dos.write(ENVELOPE_MAGIC)
            dos.writeByte(ENVELOPE_VERSION)
            writeChunk(dos, accountBytes)
            writeChunk(dos, policyBytes)
            writeChunk(dos, envelope.iv)
            writeChunk(dos, envelope.wrappedKey)
            writeChunk(dos, envelope.ciphertext)
        }
        return out.toByteArray()
    }

    private fun writeChunk(dos: DataOutputStream, bytes: ByteArray) {
        dos.writeInt(bytes.size)
        dos.write(bytes)
    }

    private fun readChunk(dis: DataInputStream, maxRemaining: Int): ByteArray {
        val len = dis.readInt()
        if (len < 0 || len > maxRemaining) {
            throw SecureStoreException("failed")
        }
        val buf = ByteArray(len)
        dis.readFully(buf)
        return buf
    }

    private fun readAccountHeader(file: File): String {
        val raw = file.readBytes()
        val dis = DataInputStream(ByteArrayInputStream(raw))
        val magic = ByteArray(ENVELOPE_MAGIC.size)
        try {
            dis.readFully(magic)
            if (!magic.contentEquals(ENVELOPE_MAGIC)) throw SecureStoreException("failed")
            val version = dis.readUnsignedByte()
            if (version != ENVELOPE_VERSION) throw SecureStoreException("failed")
            val accountBytes = readChunk(dis, raw.size)
            return String(accountBytes, Charsets.UTF_8)
        } catch (_: EOFException) {
            throw SecureStoreException("failed")
        }
    }

    private fun decodeEnvelope(file: File): Envelope {
        val raw = file.readBytes()
        val dis = DataInputStream(ByteArrayInputStream(raw))
        val magic = ByteArray(ENVELOPE_MAGIC.size)
        try {
            dis.readFully(magic)
            if (!magic.contentEquals(ENVELOPE_MAGIC)) throw SecureStoreException("failed")
            val version = dis.readUnsignedByte()
            if (version != ENVELOPE_VERSION) throw SecureStoreException("failed")
            val account = String(readChunk(dis, raw.size), Charsets.UTF_8)
            val policy = String(readChunk(dis, raw.size), Charsets.UTF_8)
            val iv = readChunk(dis, raw.size)
            val wrappedKey = readChunk(dis, raw.size)
            val ciphertext = readChunk(dis, raw.size)
            if (dis.available() != 0) throw SecureStoreException("failed")
            return Envelope(
                account = account,
                policy = policy,
                iv = iv,
                wrappedKey = wrappedKey,
                ciphertext = ciphertext,
            )
        } catch (_: EOFException) {
            throw SecureStoreException("failed")
        }
    }

    private fun writeAtomically(target: File, data: ByteArray) {
        val parent = target.parentFile ?: throw IOException("missing parent directory")
        if (!parent.exists() && !parent.mkdirs() && !parent.exists()) {
            throw IOException("cannot create store directory")
        }
        val tmp = File(parent, "${target.name}.${UUID.randomUUID()}.tmp")
        var moved = false
        try {
            FileOutputStream(tmp).use { fos ->
                fos.write(data)
                fos.flush()
                fos.fd.sync()
            }
            try {
                Files.move(
                    tmp.toPath(),
                    target.toPath(),
                    StandardCopyOption.REPLACE_EXISTING,
                    StandardCopyOption.ATOMIC_MOVE,
                )
                moved = true
            } catch (_: AtomicMoveNotSupportedException) {
                Files.move(
                    tmp.toPath(),
                    target.toPath(),
                    StandardCopyOption.REPLACE_EXISTING,
                )
                moved = true
            }
        } finally {
            if (!moved) {
                tmp.delete()
            }
        }
    }

    companion object {
        internal const val POLICY_BIOMETRY_CURRENT_SET = "biometryCurrentSet"
        internal const val POLICY_DEVICE_BOUND = "whenUnlockedThisDeviceOnly"
        private const val STORE_SUBDIR = "secure_store"
        private const val ENVELOPE_EXTENSION = ".dat"
        private const val KEY_PREFIX_BIO = "keelune.v1.bio."
        private const val KEY_PREFIX_DEV = "keelune.v1.dev."
        private const val NEGATIVE_BUTTON_TEXT = "取消"
        private const val AES_KEY_BYTES = 32
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
        private const val ENVELOPE_VERSION = 1
        private val ENVELOPE_MAGIC = byteArrayOf(0x4B, 0x4C, 0x53, 0x53)

        internal fun sha256Hex(input: String): String {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(input.toByteArray(Charsets.UTF_8))
            val hex = StringBuilder(digest.size * 2)
            for (b in digest) {
                val value = b.toInt() and 0xff
                hex.append(Character.forDigit(value ushr 4, 16))
                hex.append(Character.forDigit(value and 0x0f, 16))
            }
            return hex.toString()
        }

        private fun defaultMainDispatcher(): (() -> Unit) -> Unit {
            val looper = Looper.getMainLooper() ?: return { block -> block() }
            val handler = Handler(looper)
            return { block -> handler.post(block) }
        }
    }
}
