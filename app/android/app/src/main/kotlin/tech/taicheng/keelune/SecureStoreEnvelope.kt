package tech.taicheng.keelune

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.file.NoSuchFileException
import java.nio.file.Path
import java.security.MessageDigest
import java.security.PublicKey
import java.security.SecureRandom
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal data class KlssEnvelope(
    val version: Int,
    val account: String,
    val policy: String,
    val iv: ByteArray,
    val wrappedKey: ByteArray,
    val ciphertext: ByteArray,
)

internal object KlssEnvelopeCodec {
    const val ENVELOPE_EXTENSION = ".dat"
    const val ENVELOPE_VERSION_V1 = 1
    const val ENVELOPE_VERSION_V2 = 2
    private const val AES_KEY_BYTES = 32
    private const val GCM_IV_BYTES = 12
    private const val GCM_TAG_BITS = 128
    private const val MAX_ACCOUNT_BYTES = 64 * 1024
    private const val MAX_POLICY_BYTES = 1024
    private const val MAX_ENVELOPE_BYTES = 16 * 1024 * 1024
    private const val STREAM_BUFFER_BYTES = 4096
    private val ENVELOPE_MAGIC = byteArrayOf(0x4B, 0x4C, 0x53, 0x53)

    fun sealBiometricEnvelope(
        account: String,
        policy: String,
        plaintext: ByteArray,
        publicKey: PublicKey,
        random: SecureRandom,
    ): ByteArray {
        val dek = ByteArray(AES_KEY_BYTES)
        val iv = ByteArray(GCM_IV_BYTES)
        try {
            random.nextBytes(dek)
            random.nextBytes(iv)
            val aesCipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
            aesCipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(dek, "AES"), GCMParameterSpec(GCM_TAG_BITS, iv))
            aesCipher.updateAAD(buildAad(ENVELOPE_VERSION_V2, account, policy))
            val ciphertext = aesCipher.doFinal(plaintext)
            val rsaCipher = Cipher.getInstance(AndroidKeyStoreBackend.RSA_OAEP_TRANSFORMATION)
            rsaCipher.init(Cipher.ENCRYPT_MODE, publicKey, AndroidKeyStoreBackend.rsaOaepSpec())
            val wrappedKey = rsaCipher.doFinal(dek)
            return encode(
                KlssEnvelope(
                    version = ENVELOPE_VERSION_V2,
                    account = account,
                    policy = policy,
                    iv = iv,
                    wrappedKey = wrappedKey,
                    ciphertext = ciphertext,
                ),
            )
        } finally {
            dek.fill(0)
        }
    }

    fun unsealBiometricEnvelope(
        envelope: KlssEnvelope,
        rsaCipher: Cipher,
    ): ByteArray {
        var dek: ByteArray? = null
        return try {
            dek = rsaCipher.doFinal(envelope.wrappedKey)
            val aesCipher = Cipher.getInstance(AndroidKeyStoreBackend.AES_GCM_TRANSFORMATION)
            aesCipher.init(
                Cipher.DECRYPT_MODE,
                SecretKeySpec(dek, "AES"),
                GCMParameterSpec(GCM_TAG_BITS, envelope.iv),
            )
            aadFor(envelope)?.let { aesCipher.updateAAD(it) }
            aesCipher.doFinal(envelope.ciphertext)
        } finally {
            dek?.fill(0)
        }
    }

    fun buildAad(version: Int, account: String, policy: String): ByteArray {
        val out = ByteArrayOutputStream()
        DataOutputStream(out).use { dos ->
            dos.write(ENVELOPE_MAGIC)
            dos.writeByte(version)
            writeChunk(dos, account.toByteArray(Charsets.UTF_8))
            writeChunk(dos, policy.toByteArray(Charsets.UTF_8))
        }
        return out.toByteArray()
    }

    fun aadFor(envelope: KlssEnvelope): ByteArray? =
        if (envelope.version >= ENVELOPE_VERSION_V2) {
            buildAad(envelope.version, envelope.account, envelope.policy)
        } else {
            null
        }

    fun encode(envelope: KlssEnvelope): ByteArray {
        val accountBytes = envelope.account.toByteArray(Charsets.UTF_8)
        val policyBytes = envelope.policy.toByteArray(Charsets.UTF_8)
        val out = ByteArrayOutputStream()
        DataOutputStream(out).use { dos ->
            dos.write(ENVELOPE_MAGIC)
            dos.writeByte(envelope.version)
            writeChunk(dos, accountBytes)
            writeChunk(dos, policyBytes)
            writeChunk(dos, envelope.iv)
            writeChunk(dos, envelope.wrappedKey)
            writeChunk(dos, envelope.ciphertext)
        }
        return out.toByteArray()
    }

    fun listAccounts(dir: File): List<String> {
        if (!dir.exists() || !dir.isDirectory) {
            return emptyList()
        }
        val files = dir.listFiles { file ->
            file.isFile && file.name.endsWith(ENVELOPE_EXTENSION)
        } ?: throw IOException("failed to list secure store directory")
        return files.mapNotNull { file ->
            try {
                readAccountHeader(file)
            } catch (e: NoSuchFileException) {
                if (!file.exists()) null else throw e
            } catch (e: FileNotFoundException) {
                if (!file.exists()) null else throw e
            }
        }.sorted()
    }

    fun readAccountHeader(file: File): String {
        if (!file.isFile) throw SecureStoreException("failed")
        return FileInputStream(file).use { fis ->
            readAccountHeader(fis)
        }
    }

    fun readAccountHeader(
        input: InputStream,
        maxAccountBytes: Int = MAX_ACCOUNT_BYTES,
    ): String {
        val dis = DataInputStream(input)
        val prefix = ByteArray(ENVELOPE_MAGIC.size + 1 + 4)
        try {
            dis.readFully(prefix)
            for (i in ENVELOPE_MAGIC.indices) {
                if (prefix[i] != ENVELOPE_MAGIC[i]) {
                    throw SecureStoreException("failed")
                }
            }
            val version = prefix[ENVELOPE_MAGIC.size].toInt() and 0xFF
            if (version != ENVELOPE_VERSION_V1 && version != ENVELOPE_VERSION_V2) {
                throw SecureStoreException("failed")
            }
            val lenOffset = ENVELOPE_MAGIC.size + 1
            val accountLen = ((prefix[lenOffset].toInt() and 0xFF) shl 24) or
                ((prefix[lenOffset + 1].toInt() and 0xFF) shl 16) or
                ((prefix[lenOffset + 2].toInt() and 0xFF) shl 8) or
                (prefix[lenOffset + 3].toInt() and 0xFF)
            if (accountLen <= 0 || accountLen > maxAccountBytes) {
                throw SecureStoreException("failed")
            }
            val accountBytes = ByteArray(accountLen)
            dis.readFully(accountBytes)
            return decodeStrictUtf8(accountBytes)
        } catch (_: EOFException) {
            throw SecureStoreException("failed")
        }
    }

    fun decode(file: File): KlssEnvelope {
        if (!file.isFile) throw SecureStoreException("failed")
        val fileLen = file.length()
        if (fileLen <= 0L || fileLen > MAX_ENVELOPE_BYTES) {
            throw SecureStoreException("failed")
        }
        return FileInputStream(file).use { fis ->
            val dis = DataInputStream(BufferedInputStream(fis, STREAM_BUFFER_BYTES))
            val magic = ByteArray(ENVELOPE_MAGIC.size)
            try {
                dis.readFully(magic)
                if (!magic.contentEquals(ENVELOPE_MAGIC)) throw SecureStoreException("failed")
                val version = dis.readUnsignedByte()
                if (version != ENVELOPE_VERSION_V1 && version != ENVELOPE_VERSION_V2) {
                    throw SecureStoreException("failed")
                }
                var remaining = minOf(fileLen.toInt(), MAX_ENVELOPE_BYTES) - ENVELOPE_MAGIC.size - 1
                val accountBytes = readBoundedChunk(dis, minOf(remaining, MAX_ACCOUNT_BYTES))
                remaining -= 4 + accountBytes.size
                val account = decodeStrictUtf8(accountBytes)
                if (account.isEmpty()) throw SecureStoreException("failed")

                val policyBytes = readBoundedChunk(dis, minOf(remaining, MAX_POLICY_BYTES))
                remaining -= 4 + policyBytes.size
                val policy = decodeStrictUtf8(policyBytes)
                if (policy.isEmpty()) throw SecureStoreException("failed")

                val iv = readBoundedChunk(dis, remaining)
                remaining -= 4 + iv.size
                val wrappedKey = readBoundedChunk(dis, remaining)
                remaining -= 4 + wrappedKey.size
                val ciphertext = readBoundedChunk(dis, remaining)
                if (dis.read() != -1) throw SecureStoreException("failed")
                KlssEnvelope(
                    version = version,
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
    }

    fun writeAtomically(
        target: File,
        data: ByteArray,
        atomicMover: (Path, Path) -> Unit,
    ) {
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
            atomicMover(tmp.toPath(), target.toPath())
            moved = true
        } finally {
            if (!moved) {
                tmp.delete()
            }
        }
    }

    fun sha256Hex(input: String): String {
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

    private fun writeChunk(dos: DataOutputStream, bytes: ByteArray) {
        dos.writeInt(bytes.size)
        dos.write(bytes)
    }

    private fun readBoundedChunk(dis: DataInputStream, maxBytes: Int): ByteArray {
        if (maxBytes < 4) throw SecureStoreException("failed")
        val len = dis.readInt()
        if (len < 0 || len > maxBytes - 4) {
            throw SecureStoreException("failed")
        }
        val buf = ByteArray(len)
        dis.readFully(buf)
        return buf
    }

    private fun decodeStrictUtf8(bytes: ByteArray): String {
        val decoder = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        return try {
            decoder.decode(ByteBuffer.wrap(bytes)).toString()
        } catch (_: CharacterCodingException) {
            throw SecureStoreException("failed")
        }
    }
}
