package tech.taicheng.keelune

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import java.security.GeneralSecurityException
import java.security.InvalidAlgorithmParameterException
import java.security.Key
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.KeyStoreException
import java.security.PrivateKey
import java.security.ProviderException
import java.security.PublicKey
import java.security.cert.Certificate
import java.security.interfaces.RSAPublicKey
import java.security.spec.MGF1ParameterSpec
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource

internal class KeyMissingException : GeneralSecurityException("key missing")

internal data class SymmetricCiphertext(
    val iv: ByteArray,
    val ciphertext: ByteArray,
)

internal interface KeyBackend {
    fun getOrCreateRsaPublicKey(alias: String): PublicKey
    fun createRsaDecryptCipher(alias: String): Cipher
    fun encryptWithSymmetricKey(
        alias: String,
        plaintext: ByteArray,
        aad: ByteArray? = null,
    ): SymmetricCiphertext
    fun decryptWithSymmetricKey(
        alias: String,
        iv: ByteArray,
        ciphertext: ByteArray,
        aad: ByteArray? = null,
    ): ByteArray
    fun deleteKey(alias: String)
}

internal interface KeyStoreEntryAccess {
    fun containsAlias(alias: String): Boolean
    fun getCertificate(alias: String): Certificate?
    fun getKey(alias: String): Key?
    fun generateRsaPublicKey(alias: String): PublicKey
    fun generateDeviceBoundAesKey(alias: String): SecretKey
    fun deleteEntry(alias: String)
}

internal class PlatformAndroidKeyStoreEntryAccess : KeyStoreEntryAccess {
    // KeyStore methods synchronize internally; one loaded handle serves every call.
    private val keyStore: KeyStore by lazy {
        KeyStore.getInstance(ANDROID_KEY_STORE).apply { load(null) }
    }

    override fun containsAlias(alias: String): Boolean = keyStore.containsAlias(alias)

    override fun getCertificate(alias: String): Certificate? = keyStore.getCertificate(alias)

    override fun getKey(alias: String): Key? = keyStore.getKey(alias, null)

    override fun generateRsaPublicKey(alias: String): PublicKey {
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

    override fun generateDeviceBoundAesKey(alias: String): SecretKey {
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

    override fun deleteEntry(alias: String) {
        if (keyStore.containsAlias(alias)) {
            keyStore.deleteEntry(alias)
        }
    }

    private companion object {
        private const val ANDROID_KEY_STORE = "AndroidKeyStore"
        private const val RSA_KEY_BITS = 2048
        private const val AES_KEY_BITS = 256
    }
}

internal class AndroidKeyStoreBackend internal constructor(
    private val entryAccess: KeyStoreEntryAccess,
    private val rsaDecryptCipherFactory: (PrivateKey) -> Cipher = defaultRsaDecryptCipherFactory(),
) : KeyBackend {
    constructor() : this(entryAccess = PlatformAndroidKeyStoreEntryAccess())

    override fun getOrCreateRsaPublicKey(alias: String): PublicKey {
        if (!entryAccess.containsAlias(alias)) {
            return entryAccess.generateRsaPublicKey(alias)
        }
        val certificate = entryAccess.getCertificate(alias)
            ?: throw KeyStoreException("missing certificate for existing keystore alias")
        val publicKey = certificate.publicKey as? RSAPublicKey
            ?: throw KeyStoreException("existing keystore certificate is not an RSA public key")
        val privateKey = entryAccess.getKey(alias) as? PrivateKey
            ?: throw KeyStoreException("missing or invalid private key for existing keystore alias")
        rsaDecryptCipherFactory(privateKey)
        return publicKey
    }

    override fun createRsaDecryptCipher(alias: String): Cipher {
        val privateKey = entryAccess.getKey(alias) as? PrivateKey
            ?: throw KeyMissingException()
        return rsaDecryptCipherFactory(privateKey)
    }

    override fun encryptWithSymmetricKey(
        alias: String,
        plaintext: ByteArray,
        aad: ByteArray?,
    ): SymmetricCiphertext {
        val existingKey = entryAccess.getKey(alias) as? SecretKey
        val secretKey = existingKey ?: entryAccess.generateDeviceBoundAesKey(alias)
        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey)
        if (aad != null && aad.isNotEmpty()) {
            cipher.updateAAD(aad)
        }
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        return SymmetricCiphertext(iv = iv, ciphertext = ciphertext)
    }

    override fun decryptWithSymmetricKey(
        alias: String,
        iv: ByteArray,
        ciphertext: ByteArray,
        aad: ByteArray?,
    ): ByteArray {
        val secretKey = entryAccess.getKey(alias) as? SecretKey
            ?: throw KeyMissingException()
        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
        if (aad != null && aad.isNotEmpty()) {
            cipher.updateAAD(aad)
        }
        return cipher.doFinal(ciphertext)
    }

    override fun deleteKey(alias: String) {
        entryAccess.deleteEntry(alias)
    }

    companion object {
        private const val GCM_TAG_BITS = 128
        internal const val RSA_OAEP_TRANSFORMATION = "RSA/ECB/OAEPWithSHA-256AndMGF1Padding"
        internal const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"

        internal fun defaultRsaDecryptCipherFactory(): (PrivateKey) -> Cipher = { privateKey ->
            val cipher = Cipher.getInstance(RSA_OAEP_TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, privateKey, rsaOaepSpec())
            cipher
        }

        internal fun rsaOaepSpec(): OAEPParameterSpec =
            OAEPParameterSpec(
                "SHA-256",
                "MGF1",
                MGF1ParameterSpec.SHA1,
                PSource.PSpecified.DEFAULT,
            )

        internal fun keystoreSystemError(t: Throwable?): Map<String, Any>? {
            var current = t
            while (current != null) {
                val code = when (current) {
                    is KeyPermanentlyInvalidatedException -> AndroidSecureStore.KEYSTORE_CODE_PERMANENTLY_INVALIDATED
                    is UserNotAuthenticatedException -> AndroidSecureStore.KEYSTORE_CODE_USER_NOT_AUTHENTICATED
                    is KeyMissingException -> AndroidSecureStore.KEYSTORE_CODE_KEY_MISSING
                    is InvalidAlgorithmParameterException -> AndroidSecureStore.KEYSTORE_CODE_INVALID_PARAMETER
                    is ProviderException -> AndroidSecureStore.KEYSTORE_CODE_PROVIDER
                    is KeyStoreException -> AndroidSecureStore.KEYSTORE_CODE_KEYSTORE
                    is GeneralSecurityException -> AndroidSecureStore.KEYSTORE_CODE_GENERAL_SECURITY
                    else -> null
                }
                if (code != null) {
                    return mapOf("domain" to AndroidSecureStore.DOMAIN_ANDROID_KEYSTORE, "code" to code)
                }
                current = current.cause
            }
            return null
        }

        internal fun mapUnexpectedSystemError(t: Throwable?): Map<String, Any>? =
            findErrnoInChain(t)?.let { mapOf("domain" to "posix", "code" to it) }
                ?: keystoreSystemError(t)
    }
}
