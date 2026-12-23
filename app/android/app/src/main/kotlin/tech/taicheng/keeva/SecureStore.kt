package tech.taicheng.keeva

import android.content.Context
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.UserNotAuthenticatedException
import androidx.fragment.app.FragmentActivity
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Path
import java.security.GeneralSecurityException
import java.security.ProviderException
import java.security.PublicKey
import java.security.SecureRandom
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher

internal class AndroidSecureStore internal constructor(
    private val storageRootProvider: () -> File,
    private val keyBackend: KeyBackend,
    private val biometricAuthenticator: BiometricAuthenticator,
    private val negativeButtonText: String,
    workerExecutor: Executor = SecureStoreDefaults.readExecutor(),
    writeExecutor: Executor = workerExecutor,
    private val mainDispatcher: (() -> Unit) -> Unit = SecureStoreDefaults.mainDispatcher(),
    private val random: SecureRandom = SecureRandom(),
    private val atomicMover: (Path, Path) -> Unit = SecureStoreDefaults.atomicMover(),
) : SecureStorePort {
    constructor(
        context: Context,
        activityProvider: () -> FragmentActivity?,
        supportDirProvider: () -> File,
    ) : this(
        storageRootProvider = supportDirProvider,
        keyBackend = AndroidKeyStoreBackend(),
        biometricAuthenticator = AndroidBiometricAuthenticator(
            context = context.applicationContext,
            activityProvider = activityProvider,
        ),
        negativeButtonText = context.applicationContext.getString(R.string.secure_store_cancel),
        workerExecutor = SecureStoreDefaults.readExecutor(),
        writeExecutor = SecureStoreDefaults.writeExecutor(),
    )

    private val runner = SecureStoreOperationRunner(
        readExecutor = workerExecutor,
        writeExecutor = writeExecutor,
        mainDispatcher = mainDispatcher,
    )

    override fun put(
        account: String,
        bytes: ByteArray,
        policy: String,
        prompt: String,
        callback: (Result<Unit>) -> Unit,
    ) {
        val secret = SecretBuffer(bytes)
        runner.submit(
            callback = callback,
            aliasKey = writeOrderKey(account),
            onAbandoned = { secret.wipeNow() },
        ) { op ->
            try {
                startPut(account, policy, prompt, secret, op)
            } catch (t: SecureStoreException) {
                secret.wipeNow()
                op.settle(Result.failure(t))
            } catch (t: Throwable) {
                secret.wipeNow()
                op.settle(Result.failure(mapUnexpectedFailure(t)))
            }
        }
    }

    private fun previousPolicy(account: String): String? {
        val file = envelopeFile(account)
        if (!file.exists()) return null
        return KlssEnvelopeCodec.decode(file).policy
    }

    private fun startPut(
        account: String,
        policy: String,
        prompt: String,
        secret: SecretBuffer,
        op: SecureStoreOperationRunner.PendingOperation<Unit>,
    ) {
        if (account.isEmpty()) {
            throw SecureStoreException("invalidArgument")
        }
        when (policy) {
            POLICY_BIOMETRY_CURRENT_SET -> startBiometricPut(account, policy, prompt, secret, op)
            POLICY_DEVICE_BOUND -> {
                val policyChanged = previousPolicy(account) != policy
                putDeviceBound(account, policy, policyChanged, secret, op)
            }
            else -> throw SecureStoreException("unavailable")
        }
    }

    private fun startBiometricPut(
        account: String,
        policy: String,
        prompt: String,
        secret: SecretBuffer,
        op: SecureStoreOperationRunner.PendingOperation<Unit>,
    ) {
        val trimmedPrompt = validateBiometricPrompt(prompt)
        val policyChanged = previousPolicy(account) != policy
        val prepared = prepareBiometricKey(bioAlias(account))
        if (runner.isClosed || op.isSettled()) {
            secret.wipeNow()
            op.settleCancelled()
            return
        }
        mainDispatcher {
            launchBiometricAuth(
                prompt = trimmedPrompt,
                cipher = prepared.cipher,
                op = op,
                onAborted = { secret.wipeNow() },
            ) {
                runner.executeWorker(
                    op = op,
                    aliasKey = writeOrderKey(account),
                    onAbandoned = { secret.wipeNow() },
                ) {
                    completeBiometricPut(
                        account = account,
                        policy = policy,
                        policyChanged = policyChanged,
                        publicKey = prepared.publicKey,
                        secret = secret,
                        op = op,
                    )
                }
            }
        }
    }

    private fun prepareBiometricKey(alias: String): PreparedBiometricKey = try {
        createBiometricKeyAndCipher(alias)
    } catch (_: KeyPermanentlyInvalidatedException) {
        try {
            keyBackend.deleteKey(alias)
            createBiometricKeyAndCipher(alias)
        } catch (e: ProviderException) {
            throw SecureStoreException("unavailable", keystoreSystemError(e))
        } catch (e: GeneralSecurityException) {
            throw SecureStoreException("unavailable", keystoreSystemError(e))
        }
    } catch (e: ProviderException) {
        throw SecureStoreException("unavailable", keystoreSystemError(e))
    } catch (e: GeneralSecurityException) {
        throw SecureStoreException("unavailable", keystoreSystemError(e))
    }

    private fun createBiometricKeyAndCipher(alias: String): PreparedBiometricKey {
        val publicKey = keyBackend.getOrCreateRsaPublicKey(alias)
        val cipher = keyBackend.createRsaDecryptCipher(alias)
        return PreparedBiometricKey(publicKey = publicKey, cipher = cipher)
    }

    private fun completeBiometricPut(
        account: String,
        policy: String,
        policyChanged: Boolean,
        publicKey: PublicKey,
        secret: SecretBuffer,
        op: SecureStoreOperationRunner.PendingOperation<Unit>,
    ) {
        try {
            if (runner.isClosed || op.isSettled()) {
                secret.wipeNow()
                op.settleCancelled()
                return
            }
            val plaintext = secret.acquireForCrypto(runner, op)
            if (plaintext == null) {
                op.settleCancelled()
                return
            }
            val encoded = try {
                KlssEnvelopeCodec.sealBiometricEnvelope(account, policy, plaintext, publicKey, random)
            } finally {
                secret.releaseAfterCrypto()
            }
            if (runner.isClosed || op.isSettled()) {
                op.settleCancelled()
                return
            }
            KlssEnvelopeCodec.writeAtomically(envelopeFile(account), encoded, atomicMover)
            if (policyChanged) {
                keyBackend.deleteKey(deviceAlias(account))
            }
            op.settle(Result.success(Unit))
        } catch (t: SecureStoreException) {
            secret.wipeNow()
            op.settle(Result.failure(t))
        } catch (t: Throwable) {
            secret.wipeNow()
            op.settle(Result.failure(mapUnexpectedFailure(t)))
        }
    }

    private fun putDeviceBound(
        account: String,
        policy: String,
        policyChanged: Boolean,
        secret: SecretBuffer,
        op: SecureStoreOperationRunner.PendingOperation<Unit>,
    ) {
        val plaintext = secret.acquireForCrypto(runner, op)
        if (plaintext == null) {
            op.settleCancelled()
            return
        }
        val aad = KlssEnvelopeCodec.buildAad(KlssEnvelopeCodec.ENVELOPE_VERSION_V2, account, policy)
        val encrypted = try {
            keyBackend.encryptWithSymmetricKey(deviceAlias(account), plaintext, aad)
        } catch (e: Throwable) {
            throw mapKeyAccessFailure(e)
        } finally {
            secret.releaseAfterCrypto()
        }
        if (runner.isClosed || op.isSettled()) {
            op.settleCancelled()
            return
        }
        val encoded = KlssEnvelopeCodec.encode(
            KlssEnvelope(
                version = KlssEnvelopeCodec.ENVELOPE_VERSION_V2,
                account = account,
                policy = policy,
                iv = encrypted.iv,
                wrappedKey = ByteArray(0),
                ciphertext = encrypted.ciphertext,
            ),
        )
        KlssEnvelopeCodec.writeAtomically(envelopeFile(account), encoded, atomicMover)
        if (policyChanged) {
            keyBackend.deleteKey(bioAlias(account))
        }
        op.settle(Result.success(Unit))
    }

    override fun get(
        account: String,
        prompt: String,
        interactive: Boolean,
        callback: (Result<ByteArray>) -> Unit,
    ) {
        runner.submit(callback = callback) { op ->
            try {
                getSync(account, prompt, interactive, op)
            } catch (t: SecureStoreException) {
                op.settle(Result.failure(t))
            } catch (t: Throwable) {
                op.settle(Result.failure(mapUnexpectedFailure(t)))
            }
        }
    }

    private fun getSync(
        account: String,
        prompt: String,
        interactive: Boolean,
        op: SecureStoreOperationRunner.PendingOperation<ByteArray>,
    ) {
        if (account.isEmpty()) {
            op.settle(Result.failure(SecureStoreException("invalidArgument")))
            return
        }
        val file = envelopeFile(account)
        if (!file.isFile) {
            op.settle(Result.failure(SecureStoreException("notFound")))
            return
        }
        val envelope = KlssEnvelopeCodec.decode(file)
        if (envelope.account != account) {
            op.settle(Result.failure(SecureStoreException("notFound")))
            return
        }
        when (envelope.policy) {
            POLICY_BIOMETRY_CURRENT_SET -> {
                if (!interactive) {
                    op.settle(Result.failure(SecureStoreException("unavailable")))
                } else {
                    startBiometricGet(account, prompt, file, envelope, op)
                }
            }
            POLICY_DEVICE_BOUND -> op.settle(decryptDeviceBound(account, file, envelope))
            else -> op.settle(Result.failure(SecureStoreException("unavailable")))
        }
    }

    private fun validateBiometricPrompt(prompt: String): String {
        val trimmedPrompt = prompt.trim()
        if (trimmedPrompt.isEmpty()) {
            throw SecureStoreException("unavailable")
        }
        if (negativeButtonText.isBlank()) {
            throw SecureStoreException("failed")
        }
        return trimmedPrompt
    }

    private fun startBiometricGet(
        account: String,
        prompt: String,
        file: File,
        envelope: KlssEnvelope,
        op: SecureStoreOperationRunner.PendingOperation<ByteArray>,
    ) {
        val trimmedPrompt = validateBiometricPrompt(prompt)
        val cipher = try {
            keyBackend.createRsaDecryptCipher(bioAlias(account))
        } catch (e: KeyPermanentlyInvalidatedException) {
            purgeAccount(account, file)
            op.settle(Result.failure(SecureStoreException("notFound", keystoreSystemError(e))))
            return
        } catch (e: KeyMissingException) {
            op.settle(handleMissingKeyFile(file, e))
            return
        } catch (e: Throwable) {
            op.settle(Result.failure(mapKeyAccessFailure(e)))
            return
        }
        mainDispatcher {
            launchBiometricAuth(
                prompt = trimmedPrompt,
                cipher = cipher,
                op = op,
            ) { authedCipher ->
                runner.executeWorker(op) {
                    op.settle(decryptBiometricEnvelope(account, file, envelope, authedCipher))
                }
            }
        }
    }

    private fun <T> launchBiometricAuth(
        prompt: String,
        cipher: Cipher,
        op: SecureStoreOperationRunner.PendingOperation<T>,
        onAborted: () -> Unit = {},
        onSucceeded: (Cipher) -> Unit,
    ) {
        if (runner.isClosed || op.isSettled()) {
            onAborted()
            op.settleCancelled()
            return
        }
        val authCompleted = AtomicBoolean(false)
        val handle = try {
            biometricAuthenticator.authenticate(
                prompt = prompt,
                negativeButtonText = negativeButtonText,
                cipher = cipher,
            ) { authResult ->
                authCompleted.set(true)
                op.detachBiometricHandle()
                if (runner.isClosed || op.isSettled()) {
                    onAborted()
                    op.settleCancelled()
                    return@authenticate
                }
                when (authResult) {
                    is BiometricAuthResult.Failed -> {
                        onAborted()
                        op.settle(
                            Result.failure(SecureStoreException(authResult.code, authResult.systemError)),
                        )
                    }
                    is BiometricAuthResult.Succeeded -> onSucceeded(authResult.cipher)
                }
            }
        } catch (t: Throwable) {
            onAborted()
            op.settle(Result.failure(mapUnexpectedFailure(t)))
            return
        }
        if (!authCompleted.get()) {
            op.setBiometricHandle(handle)
        }
    }

    private data class PreparedBiometricKey(
        val publicKey: PublicKey,
        val cipher: Cipher,
    )

    private class SecretBuffer(private val bytes: ByteArray) {
        private enum class State {
            ALIVE,
            IN_USE,
            WIPED,
        }

        private val lock = Any()
        private var state = State.ALIVE

        fun wipeNow() {
            synchronized(lock) {
                if (state == State.ALIVE) {
                    bytes.fill(0)
                    state = State.WIPED
                }
            }
        }

        fun acquireForCrypto(
            runner: SecureStoreOperationRunner,
            op: SecureStoreOperationRunner.PendingOperation<*>,
        ): ByteArray? {
            synchronized(lock) {
                if (runner.isClosed || op.isSettled() || state != State.ALIVE) {
                    if (state == State.ALIVE) {
                        bytes.fill(0)
                        state = State.WIPED
                    }
                    return null
                }
                state = State.IN_USE
                return bytes
            }
        }

        fun releaseAfterCrypto() {
            synchronized(lock) {
                if (state != State.WIPED) {
                    bytes.fill(0)
                    state = State.WIPED
                }
            }
        }
    }

    private fun decryptDeviceBound(
        account: String,
        file: File,
        envelope: KlssEnvelope,
    ): Result<ByteArray> = try {
        val plaintext = keyBackend.decryptWithSymmetricKey(
            alias = deviceAlias(account),
            iv = envelope.iv,
            ciphertext = envelope.ciphertext,
            aad = KlssEnvelopeCodec.aadFor(envelope),
        )
        Result.success(plaintext)
    } catch (e: KeyPermanentlyInvalidatedException) {
        purgeAccount(account, file)
        Result.failure(SecureStoreException("notFound", keystoreSystemError(e)))
    } catch (e: KeyMissingException) {
        handleMissingKeyFile(file, e)
    } catch (e: Throwable) {
        Result.failure(mapKeyAccessFailure(e))
    }

    private fun handleMissingKeyFile(file: File, error: KeyMissingException): Result<ByteArray> =
        if (file.exists() && !file.delete()) {
            Result.failure(SecureStoreException("failed"))
        } else {
            Result.failure(SecureStoreException("notFound", keystoreSystemError(error)))
        }

    private fun decryptBiometricEnvelope(
        account: String,
        file: File,
        envelope: KlssEnvelope,
        rsaCipher: Cipher,
    ): Result<ByteArray> = try {
        Result.success(KlssEnvelopeCodec.unsealBiometricEnvelope(envelope, rsaCipher))
    } catch (e: KeyPermanentlyInvalidatedException) {
        runCatching { purgeAccount(account, file) }
        Result.failure(SecureStoreException("notFound", keystoreSystemError(e)))
    } catch (e: UserNotAuthenticatedException) {
        Result.failure(SecureStoreException("unavailable", keystoreSystemError(e)))
    } catch (t: SecureStoreException) {
        Result.failure(t)
    } catch (t: Throwable) {
        Result.failure(mapUnexpectedFailure(t))
    }

    override fun delete(account: String, callback: (Result<Unit>) -> Unit) {
        runner.submit(
            callback = callback,
            aliasKey = writeOrderKey(account),
        ) { op ->
            op.settle(
                runStoreCatching {
                    if (account.isEmpty()) throw SecureStoreException("invalidArgument")
                    purgeAccount(account, envelopeFile(account))
                },
            )
        }
    }

    override fun list(callback: (Result<List<String>>) -> Unit) {
        runner.submit(callback = callback) { op ->
            op.settle(runStoreCatching { KlssEnvelopeCodec.listAccounts(storeDir()) })
        }
    }

    override fun biometricCapability(callback: (Result<String>) -> Unit) {
        // BiometricManager and PackageManager calls are IPC; keep them off the main thread.
        runner.submit(callback = callback) { op ->
            op.settle(runStoreCatching { biometricAuthenticator.capability() })
        }
    }

    private inline fun <T> runStoreCatching(block: () -> T): Result<T> = try {
        Result.success(block())
    } catch (t: SecureStoreException) {
        Result.failure(t)
    } catch (t: Throwable) {
        Result.failure(mapUnexpectedFailure(t))
    }

    override fun close() {
        runner.close()
    }

    private fun writeOrderKey(account: String): String =
        if (account.isEmpty()) "empty" else sha256Hex(account)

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

    private fun storeDir(): File = File(storageRootProvider(), STORE_SUBDIR)

    private fun envelopeFile(account: String): File =
        File(storeDir(), sha256Hex(account) + KlssEnvelopeCodec.ENVELOPE_EXTENSION)

    private fun bioAlias(account: String): String =
        "$KEY_PREFIX_BIO${sha256Hex(account)}"

    private fun deviceAlias(account: String): String =
        "$KEY_PREFIX_DEV${sha256Hex(account)}"

    private fun mapKeyAccessFailure(t: Throwable): SecureStoreException =
        SecureStoreDefaults.mapKeyAccessFailure(t)

    private fun mapUnexpectedFailure(t: Throwable): SecureStoreException =
        SecureStoreDefaults.mapUnexpectedFailure(t)

    companion object {
        internal const val POLICY_BIOMETRY_CURRENT_SET = "biometryCurrentSet"
        internal const val POLICY_DEVICE_BOUND = "whenUnlockedThisDeviceOnly"
        internal const val DOMAIN_ANDROID_BIOMETRIC = "android_biometric"
        internal const val DOMAIN_ANDROID_KEYSTORE = "android_keystore"
        internal const val KEYSTORE_CODE_INVALID_PARAMETER = 1
        internal const val KEYSTORE_CODE_PROVIDER = 2
        internal const val KEYSTORE_CODE_KEYSTORE = 3
        internal const val KEYSTORE_CODE_PERMANENTLY_INVALIDATED = 4
        internal const val KEYSTORE_CODE_USER_NOT_AUTHENTICATED = 5
        internal const val KEYSTORE_CODE_KEY_MISSING = 6
        internal const val KEYSTORE_CODE_GENERAL_SECURITY = 7
        private const val STORE_SUBDIR = "secure_store"
        private const val KEY_PREFIX_BIO = "keeva.v1.bio."
        private const val KEY_PREFIX_DEV = "keeva.v1.dev."

        internal fun readAccountHeader(input: InputStream): String =
            KlssEnvelopeCodec.readAccountHeader(input)

        internal fun keystoreSystemError(t: Throwable?): Map<String, Any>? =
            AndroidKeyStoreBackend.keystoreSystemError(t)

        internal fun mapUnexpectedSystemError(t: Throwable?): Map<String, Any>? =
            AndroidKeyStoreBackend.mapUnexpectedSystemError(t)

        internal fun sha256Hex(input: String): String =
            KlssEnvelopeCodec.sha256Hex(input)
    }
}
