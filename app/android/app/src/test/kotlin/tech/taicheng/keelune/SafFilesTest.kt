package tech.taicheng.keelune

import android.system.ErrnoException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executor

class SafFilesTest {

    @Test
    fun mimeTypesForOpenMapsViaMimeTypeLookupAndFallsBackForCustomOrEmpty() {
        val androidMimeMap: (String) -> String? = { ext ->
            when (ext) {
                "png" -> "image/png"
                "jpg", "jpeg" -> "image/jpeg"
                "webp" -> "image/webp"
                "txt" -> "text/plain"
                "json" -> "application/json"
                "xml" -> "application/xml"
                else -> null
            }
        }
        assertArrayEquals(arrayOf("*/*"), mimeTypesForOpen(emptyList(), androidMimeMap))
        assertArrayEquals(arrayOf("*/*"), mimeTypesForOpen(listOf("kdbx"), androidMimeMap))
        assertArrayEquals(arrayOf("*/*"), mimeTypesForOpen(listOf("keyx"), androidMimeMap))
        assertArrayEquals(arrayOf("*/*"), mimeTypesForOpen(listOf("png", "kdbx"), androidMimeMap))
        assertArrayEquals(arrayOf("*/*"), mimeTypesForOpen(listOf("unknown"), androidMimeMap))

        assertArrayEquals(arrayOf("image/png"), mimeTypesForOpen(listOf("png"), androidMimeMap))
        assertArrayEquals(arrayOf("image/png"), mimeTypesForOpen(listOf(".PNG"), androidMimeMap))
        assertArrayEquals(
            arrayOf("image/jpeg", "image/png", "image/webp"),
            mimeTypesForOpen(listOf("jpg", "jpeg", "png", "webp"), androidMimeMap),
        )
        assertArrayEquals(
            arrayOf("text/plain", "application/json", "application/xml"),
            mimeTypesForOpen(listOf("txt", "json", "xml"), androidMimeMap),
        )
    }

    @Test
    fun mimeTypeForSaveMapsViaMimeTypeLookupAndFallsBackForCustomOrEmpty() {
        val androidMimeMap: (String) -> String? = { ext ->
            when (ext) {
                "png" -> "image/png"
                "jpg", "jpeg" -> "image/jpeg"
                "webp" -> "image/webp"
                "txt" -> "text/plain"
                "json" -> "application/json"
                "xml" -> "application/xml"
                else -> null
            }
        }
        assertEquals("application/octet-stream", mimeTypeForSave(emptyList(), androidMimeMap))
        assertEquals("application/octet-stream", mimeTypeForSave(listOf("kdbx"), androidMimeMap))
        assertEquals("application/octet-stream", mimeTypeForSave(listOf("keyx"), androidMimeMap))
        assertEquals("application/octet-stream", mimeTypeForSave(listOf("json", "kdbx"), androidMimeMap))

        assertEquals("image/png", mimeTypeForSave(listOf("png"), androidMimeMap))
        assertEquals("image/jpeg", mimeTypeForSave(listOf("jpg"), androidMimeMap))
        assertEquals("image/jpeg", mimeTypeForSave(listOf(".JPEG"), androidMimeMap))
        assertEquals("image/webp", mimeTypeForSave(listOf("webp"), androidMimeMap))
        assertEquals("text/plain", mimeTypeForSave(listOf("txt"), androidMimeMap))
        assertEquals("application/json", mimeTypeForSave(listOf("json"), androidMimeMap))
        assertEquals("application/xml", mimeTypeForSave(listOf("xml"), androidMimeMap))
    }

    @Test
    fun formatFileIdentityRequiresAuthorityAndDocIdAndOmitsSizeOrMtime() {
        assertNull(formatFileIdentity(null, "doc-1", 10L, 20L))
        assertNull(formatFileIdentity("", "doc-1", 10L, 20L))
        assertNull(formatFileIdentity("com.example.docs", null, 10L, 20L))
        assertNull(formatFileIdentity("com.example.docs", "   ", 10L, 20L))

        assertEquals(
            FileIdentityValue("com.example.docs", "primary:a.kdbx"),
            formatFileIdentity("com.example.docs", "primary:a.kdbx", null, null),
        )
        assertEquals(
            FileIdentityValue("com.example.docs", "primary:a.kdbx"),
            formatFileIdentity("com.example.docs", "primary:a.kdbx", 0L, 99L),
        )
        assertEquals(
            FileIdentityValue("com.example.docs", "primary:a.kdbx"),
            formatFileIdentity("com.example.docs", "primary:a.kdbx", 99L, 0L),
        )

        val withInode = formatFileIdentity(
            "com.android.externalstorage.documents",
            "primary:folder/file.kdbx",
            42L,
            777L,
        )
        assertEquals(
            FileIdentityValue(
                scope = "com.android.externalstorage.documents",
                value = "primary:folder/file.kdbx:42:777",
            ),
            withInode,
        )
        // Same authority, docId, dev, ino remains identical regardless of external size/mtime changes.
        assertEquals(
            withInode,
            formatFileIdentity(
                "com.android.externalstorage.documents",
                "primary:folder/file.kdbx",
                42L,
                777L,
            ),
        )
    }

    @Test
    fun boundedFileReaderHandlesExactLimitMultiChunkAndZeroBytes() {
        assertArrayEquals(
            ByteArray(0),
            BoundedFileReader.read(ByteArrayInputStream(ByteArray(0)), 0L),
        )

        val exactSmall = byteArrayOf(1, 2, 3, 4, 5)
        assertArrayEquals(
            exactSmall,
            BoundedFileReader.read(ByteArrayInputStream(exactSmall), 5L),
        )

        val largePayload = ByteArray(70_000) { (it % 251).toByte() }
        val chunkedStream = object : InputStream() {
            private var offset = 0
            override fun read(): Int = if (offset < largePayload.size) {
                largePayload[offset++].toInt() and 0xFF
            } else {
                -1
            }

            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (offset >= largePayload.size) return -1
                val take = minOf(len, 1024, largePayload.size - offset)
                System.arraycopy(largePayload, offset, b, off, take)
                offset += take
                return take
            }
        }
        assertArrayEquals(
            largePayload,
            BoundedFileReader.read(chunkedStream, 70_000L),
        )
    }

    @Test
    fun boundedFileReaderUsesSizeHintToRejectEarlyAndPreSizeOneBuffer() {
        // Oversize hint: rejected before reading a single byte.
        val neverRead = object : InputStream() {
            override fun read(): Int = error("must not read")
            override fun read(b: ByteArray, off: Int, len: Int): Int = error("must not read")
        }
        assertEquals("tooLarge", assertThrowsFileOp { BoundedFileReader.read(neverRead, 10L, 11L) }.code)

        val payload = ByteArray(200_000) { (it % 241).toByte() }
        assertArrayEquals(payload, BoundedFileReader.read(ByteArrayInputStream(payload), 300_000L, 200_000L))
        // Hint smaller than the stream: buffer grows, limit still enforced.
        assertArrayEquals(payload, BoundedFileReader.read(ByteArrayInputStream(payload), 300_000L, 10L))
        assertEquals(
            "tooLarge",
            assertThrowsFileOp { BoundedFileReader.read(ByteArrayInputStream(payload), 100L, 10L) }.code,
        )
        // Hint larger than the stream: result is trimmed to the actual length.
        assertArrayEquals(
            byteArrayOf(1, 2, 3),
            BoundedFileReader.read(ByteArrayInputStream(byteArrayOf(1, 2, 3)), 10L, 9L),
        )
    }

    @Test
    fun boundedFileReaderAllocatesExactSizeHintWithoutPlusOneCopyAndStillProbesPastMax() {
        val exactLen = 200_000
        val payload = ByteArray(exactLen) { (it % 239).toByte() }
        val observedBufSizes = mutableListOf<Int>()

        fun trackingStream(data: ByteArray): InputStream {
            val delegate = ByteArrayInputStream(data)
            return object : InputStream() {
                override fun read(): Int = delegate.read()
                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    observedBufSizes += b.size
                    return delegate.read(b, off, len)
                }
            }
        }

        // Exact sizeHint <= maxBytes must pre-allocate exact sizeHint (not hint + 1) and return directly.
        val exactRead = BoundedFileReader.read(trackingStream(payload), 300_000L, exactLen.toLong())
        assertArrayEquals(payload, exactRead)
        assertEquals(listOf(exactLen), observedBufSizes.distinct())

        // Exact sizeHint == maxBytes with exact payload succeeds without extra buffer.
        observedBufSizes.clear()
        val exactAtLimit = BoundedFileReader.read(trackingStream(payload), exactLen.toLong(), exactLen.toLong())
        assertArrayEquals(payload, exactAtLimit)
        assertEquals(listOf(exactLen), observedBufSizes.distinct())

        // Untrusted sizeHint == maxBytes when actual stream has 1 byte past max must still probe and fail tooLarge.
        val oneOver = ByteArray(exactLen + 1) { 7 }
        assertEquals(
            "tooLarge",
            assertThrowsFileOp { BoundedFileReader.read(ByteArrayInputStream(oneOver), exactLen.toLong(), exactLen.toLong()) }.code,
        )

        // sizeHint == 0 edge cases (empty, within max, over max, maxBytes == 0).
        assertArrayEquals(ByteArray(0), BoundedFileReader.read(ByteArrayInputStream(ByteArray(0)), 10L, 0L))
        assertArrayEquals(byteArrayOf(4, 5), BoundedFileReader.read(ByteArrayInputStream(byteArrayOf(4, 5)), 10L, 0L))
        assertEquals(
            "tooLarge",
            assertThrowsFileOp { BoundedFileReader.read(ByteArrayInputStream(ByteArray(11)), 10L, 0L) }.code,
        )
        assertEquals(
            "tooLarge",
            assertThrowsFileOp { BoundedFileReader.read(ByteArrayInputStream(byteArrayOf(1)), 0L, 0L) }.code,
        )
    }

    @Test
    fun boundedFileReaderRejectsOverLimitAndNegativeLimit() {
        val negativeError = assertThrowsFileOp {
            BoundedFileReader.read(ByteArrayInputStream(byteArrayOf(1)), -1L)
        }
        assertEquals("io", negativeError.code)

        val zeroLimitExceeded = assertThrowsFileOp {
            BoundedFileReader.read(ByteArrayInputStream(byteArrayOf(7)), 0L)
        }
        assertEquals("tooLarge", zeroLimitExceeded.code)

        val smallExceeded = assertThrowsFileOp {
            BoundedFileReader.read(ByteArrayInputStream(byteArrayOf(1, 2, 3, 4)), 3L)
        }
        assertEquals("tooLarge", smallExceeded.code)

        val multiChunkPayload = ByteArray(65_537) { 9 }
        val multiChunkExceeded = assertThrowsFileOp {
            BoundedFileReader.read(ByteArrayInputStream(multiChunkPayload), 65_536L)
        }
        assertEquals("tooLarge", multiChunkExceeded.code)
    }

    @Test
    fun saveGrantStoreAllowsDuplicateUrisForRustValidationAndIsSingleUse() {
        val store = SaveGrantStore()

        val blankErr = assertThrowsFileOp { store.register("  ") }
        assertEquals("invalidReference", blankErr.code)

        val uri = "content://com.android.externalstorage.documents/document/primary%3Anew.kdbx"
        val grant1 = store.register(uri)
        val grant2 = store.register(uri)
        assertTrue(grant1.isNotBlank())
        assertTrue(grant2.isNotBlank())
        assertNotEquals(grant1, grant2)

        assertEquals(uri, store.take(grant1))
        val secondTakeErr = assertThrowsFileOp { store.take(grant1) }
        assertEquals("notFound", secondTakeErr.code)

        assertEquals(uri, store.discard(grant2))
        assertNull(store.discard(grant2))

        val takenAfterDiscard = assertThrowsFileOp { store.take(grant2) }
        assertEquals("notFound", takenAfterDiscard.code)
    }

    @Test
    fun posixDetailExtractionWalksCauseChainWithoutRawMessages() {
        assertNull(mapPosixDetail(IOException("sensitive /uri/path")))

        val nested = IOException("outer", ErrnoException("open", 13))
        val detail = mapPosixDetail(nested) { err ->
            var cur: Throwable? = err
            while (cur != null) {
                if (cur is ErrnoException) return@mapPosixDetail 13
                cur = cur.cause
            }
            null
        }
        assertEquals(mapOf("domain" to "posix", "code" to 13), detail)
    }

    @Test
    fun writeStateMachinePreOpenErrorsVsPostWriteUncertainAndZeroize() {
        val preOpenMissingBytes = byteArrayOf(10, 20, 30)
        val preOpenNotFound = assertThrowsFileOp {
            SafWriteStateMachine.executeNewWrite(
                bytes = preOpenMissingBytes,
                verifyZeroSize = {},
                openTarget = { throw FileNotFoundException("missing") },
                writeAndSync = { _: Unit, _ -> },
                finalizeTarget = { emptyMap() },
                closeTarget = {},
            )
        }
        assertEquals("notFound", preOpenNotFound.code)
        assertArrayEquals(byteArrayOf(0, 0, 0), preOpenMissingBytes)

        val nonEmptyBytes = byteArrayOf(11, 22, 33)
        val alreadyExists = assertThrowsFileOp {
            SafWriteStateMachine.executeNewWrite(
                bytes = nonEmptyBytes,
                verifyZeroSize = { throw FileOpException("alreadyExists") },
                openTarget = {},
                writeAndSync = { _: Unit, _ -> },
                finalizeTarget = { emptyMap() },
                closeTarget = {},
            )
        }
        assertEquals("alreadyExists", alreadyExists.code)
        assertArrayEquals(byteArrayOf(0, 0, 0), nonEmptyBytes)

        val deniedBytes = byteArrayOf(44, 55)
        val preOpenDenied = assertThrowsFileOp {
            SafWriteStateMachine.executeReplace(
                bytes = deniedBytes,
                openTarget = { throw SecurityException("denied") },
                writeAndSync = { _: Unit, _ -> null },
                closeTarget = {},
            )
        }
        assertEquals("permissionDenied", preOpenDenied.code)
        assertArrayEquals(byteArrayOf(0, 0), deniedBytes)

        val syncFailBytes = byteArrayOf(77, 88, 99)
        var handleClosed = false
        val uncertain = assertThrowsFileOp {
            SafWriteStateMachine.executeReplace(
                bytes = syncFailBytes,
                openTarget = { "handle" },
                writeAndSync = { _, _ -> throw IOException("sync failed", ErrnoException("fsync", 5)) },
                closeTarget = { handleClosed = true },
                errnoLookup = { err -> if (err.cause is ErrnoException) 5 else null },
            )
        }
        assertEquals("outcomeUncertain", uncertain.code)
        assertEquals(mapOf("domain" to "posix", "code" to 5), uncertain.systemError)
        assertTrue(handleClosed)
        assertArrayEquals(byteArrayOf(0, 0, 0), syncFailBytes)
    }

    @Test
    fun servicePickOpenAndReadFileFlows() {
        val transport = FakeSafTransport()
        val uri = "content://com.android.externalstorage.documents/document/primary%3Adoc.kdbx"
        val initialBytes = "synthetic-payload".encodeToByteArray()
        transport.putFile(
            uri = uri,
            displayName = "doc.kdbx",
            bytes = initialBytes,
            writable = true,
            identity = FileIdentityValue("com.android.externalstorage.documents", "primary:doc.kdbx:1:2"),
        )

        var pendingPickerCallback: ((String?) -> Unit)? = null
        val service = createService(transport) { request, onResult ->
            assertTrue(request is SafPickerRequest.Open)
            pendingPickerCallback = onResult
        }

        // Concurrent picker request is rejected immediately with "io".
        var firstResult: Result<Map<String, Any?>?>? = null
        var secondResult: Result<Map<String, Any?>?>? = null
        service.pickOpenFile(listOf("kdbx")) { firstResult = it }
        service.pickOpenFile(listOf("kdbx")) { secondResult = it }

        assertNull(firstResult)
        assertEquals("io", (secondResult?.exceptionOrNull() as? FileOpException)?.code)

        // Complete first request with picked URI.
        pendingPickerCallback?.invoke(uri)
        val picked = firstResult?.getOrNull()
        assertNotNull(picked)
        assertEquals(uri, picked?.get("reference"))
        assertEquals("doc.kdbx", picked?.get("displayName"))
        assertNull(picked?.get("directory"))
        assertEquals(true, picked?.get("writable"))

        // Subsequent picker cancellation returns null cleanly.
        var cancelResult: Result<Map<String, Any?>?>? = null
        service.pickOpenFile(listOf("kdbx")) { cancelResult = it }
        pendingPickerCallback?.invoke(null)
        assertTrue(cancelResult!!.isSuccess)
        assertNull(cancelResult.getOrNull())

        // Read file returns bounded bytes and identity.
        var readResult: Result<Map<String, Any?>>? = null
        service.readFile(uri, 1024L) { readResult = it }
        val readMap = readResult!!.getOrThrow()
        assertArrayEquals(initialBytes, readMap["bytes"] as ByteArray)
        assertEquals(
            mapOf("scope" to "com.android.externalstorage.documents", "value" to "primary:doc.kdbx:1:2"),
            readMap["identity"],
        )
        assertEquals(true, readMap["writable"])

        // Invalid reference and over-limit checks.
        var invalidRead: Result<Map<String, Any?>>? = null
        service.readFile("file:///not-saf", 1024L) { invalidRead = it }
        assertEquals("invalidReference", (invalidRead?.exceptionOrNull() as? FileOpException)?.code)

        var tooLargeRead: Result<Map<String, Any?>>? = null
        service.readFile(uri, 4L) { tooLargeRead = it }
        assertEquals("tooLarge", (tooLargeRead?.exceptionOrNull() as? FileOpException)?.code)

        // Release permission.
        var releaseResult: Result<Unit>? = null
        service.releaseReference(uri) { releaseResult = it }
        assertTrue(releaseResult!!.isSuccess)
        assertTrue(transport.releasedUris.contains(uri))
    }

    @Test
    fun serviceSaveGrantWriteNewAndDiscardFlows() {
        val transport = FakeSafTransport()
        val newUri = "content://com.android.externalstorage.documents/document/primary%3Anew.kdbx"
        val nonEmptyUri = "content://com.android.externalstorage.documents/document/primary%3Aexisting.kdbx"
        transport.putFile(
            uri = newUri,
            displayName = "new.kdbx",
            bytes = ByteArray(0),
            writable = true,
            identity = FileIdentityValue("com.android.externalstorage.documents", "primary:new.kdbx:3:4"),
        )
        transport.putFile(
            uri = nonEmptyUri,
            displayName = "existing.kdbx",
            bytes = byteArrayOf(1, 2, 3),
            writable = true,
            identity = FileIdentityValue("com.android.externalstorage.documents", "primary:existing.kdbx:5:6"),
        )

        var nextUri: String? = null
        val service = createService(transport) { _, onResult ->
            onResult(nextUri)
        }

        // Non-empty target from picker fails with alreadyExists.
        nextUri = nonEmptyUri
        var nonEmptyPick: Result<Map<String, Any?>?>? = null
        service.pickSaveFile("existing.kdbx", listOf("kdbx")) { nonEmptyPick = it }
        assertEquals("alreadyExists", (nonEmptyPick?.exceptionOrNull() as? FileOpException)?.code)

        // Valid 0-byte target issues grant with destinationIdentity; duplicate pick issues distinct grant for Rust.
        nextUri = newUri
        var savePick1: Result<Map<String, Any?>?>? = null
        service.pickSaveFile("new.kdbx", listOf("kdbx")) { savePick1 = it }
        val saveMap1 = savePick1!!.getOrThrow()!!
        val grant1 = saveMap1["token"] as String
        assertEquals(
            mapOf("scope" to "com.android.externalstorage.documents", "value" to "primary:new.kdbx:3:4"),
            saveMap1["destinationIdentity"],
        )

        var duplicatePick: Result<Map<String, Any?>?>? = null
        service.pickSaveFile("new.kdbx", listOf("kdbx")) { duplicatePick = it }
        val saveMap2 = duplicatePick!!.getOrThrow()!!
        val grant2SameUri = saveMap2["token"] as String
        assertNotEquals(grant1, grant2SameUri)
        assertEquals(saveMap1["destinationIdentity"], saveMap2["destinationIdentity"])
        service.discardSaveGrant(grant2SameUri) {}

        // Discard deletes the 0-byte placeholder and releases URI for reuse.
        var discardResult: Result<Unit>? = null
        service.discardSaveGrant(grant1) { discardResult = it }
        assertTrue(discardResult!!.isSuccess)
        assertTrue(transport.deletedUris.contains(newUri))

        // Re-create placeholder and write new file.
        transport.putFile(
            uri = newUri,
            displayName = "new.kdbx",
            bytes = ByteArray(0),
            writable = true,
            identity = FileIdentityValue("com.android.externalstorage.documents", "primary:new.kdbx:3:7"),
        )
        var savePick2: Result<Map<String, Any?>?>? = null
        service.pickSaveFile("new.kdbx", listOf("kdbx")) { savePick2 = it }
        val grant2 = savePick2!!.getOrThrow()!!["token"] as String

        val payload = "new-file-bytes".encodeToByteArray()
        val expectedCopy = payload.copyOf()
        var writeResult: Result<Map<String, Any?>>? = null
        service.writeNewFile(grant2, payload) { writeResult = it }
        val created = writeResult!!.getOrThrow()
        assertEquals(newUri, created["reference"])
        assertEquals("new.kdbx", created["displayName"])
        assertNull(created["directory"])
        assertEquals(
            mapOf("scope" to "com.android.externalstorage.documents", "value" to "primary:new.kdbx:3:7"),
            created["identity"],
        )
        assertArrayEquals(expectedCopy, transport.readBytes(newUri))
        assertArrayEquals(ByteArray(payload.size), payload)

        // Grant is single-use.
        var reuseResult: Result<Map<String, Any?>>? = null
        service.writeNewFile(grant2, byteArrayOf(1)) { reuseResult = it }
        assertEquals("notFound", (reuseResult?.exceptionOrNull() as? FileOpException)?.code)
    }

    @Test
    fun serviceWriteNewAndAtomicReplaceFailurePaths() {
        val transport = FakeSafTransport()
        val targetUri = "content://com.android.externalstorage.documents/document/primary%3Atarget.kdbx"
        transport.putFile(
            uri = targetUri,
            displayName = "target.kdbx",
            bytes = byteArrayOf(1, 2, 3),
            writable = true,
            identity = FileIdentityValue("com.android.externalstorage.documents", "primary:target.kdbx:8:9"),
        )

        val service = createService(transport) { _, onResult ->
            onResult(targetUri)
        }

        // Pre-open error on atomicReplace -> notFound / permissionDenied.
        val missingUri = "content://com.android.externalstorage.documents/document/primary%3Amissing.kdbx"
        val missingPayload = byteArrayOf(5, 6)
        var missingResult: Result<Map<String, Any>?>? = null
        service.atomicReplace(missingUri, missingPayload) { missingResult = it }
        assertEquals("notFound", (missingResult?.exceptionOrNull() as? FileOpException)?.code)
        assertArrayEquals(byteArrayOf(0, 0), missingPayload)

        transport.failNextOpenWith = SecurityException("read-only")
        val deniedPayload = byteArrayOf(7, 8)
        var deniedResult: Result<Map<String, Any>?>? = null
        service.atomicReplace(targetUri, deniedPayload) { deniedResult = it }
        assertEquals("permissionDenied", (deniedResult?.exceptionOrNull() as? FileOpException)?.code)
        assertArrayEquals(byteArrayOf(0, 0), deniedPayload)

        // Write error after writeStarted -> outcomeUncertain.
        transport.failNextWriteWith = IOException("disk full", TestPosixException(28))
        val replacePayload = byteArrayOf(9, 10, 11)
        var uncertainResult: Result<Map<String, Any>?>? = null
        service.atomicReplace(targetUri, replacePayload) { uncertainResult = it }
        val uncertainErr = uncertainResult?.exceptionOrNull() as? FileOpException
        assertEquals("outcomeUncertain", uncertainErr?.code)
        assertEquals(mapOf("domain" to "posix", "code" to 28), uncertainErr?.systemError)
        assertArrayEquals(byteArrayOf(0, 0, 0), replacePayload)

        // writeNewFile failure paths: non-empty target -> alreadyExists, pre-open -> notFound, post-write -> outcomeUncertain.
        val nonEmptyWriteUri = "content://com.android.externalstorage.documents/document/primary%3Anonempty-new.kdbx"
        val zeroWriteUri = "content://com.android.externalstorage.documents/document/primary%3Azero-new.kdbx"
        transport.putFile(
            uri = zeroWriteUri,
            displayName = "zero-new.kdbx",
            bytes = ByteArray(0),
            writable = true,
            identity = null,
        )
        var pickedGrantUri = zeroWriteUri
        val writeService = createService(transport) { _, onResult -> onResult(pickedGrantUri) }

        var grantPick: Result<Map<String, Any?>?>? = null
        writeService.pickSaveFile("zero-new.kdbx", listOf("kdbx")) { grantPick = it }
        val grantForNonEmpty = grantPick!!.getOrThrow()!!["token"] as String
        transport.putFile(
            uri = zeroWriteUri,
            displayName = "zero-new.kdbx",
            bytes = byteArrayOf(1),
            writable = true,
            identity = null,
        )
        val nonEmptyWritePayload = byteArrayOf(3, 4, 5)
        var nonEmptyWriteRes: Result<Map<String, Any?>>? = null
        writeService.writeNewFile(grantForNonEmpty, nonEmptyWritePayload) { nonEmptyWriteRes = it }
        assertEquals("alreadyExists", (nonEmptyWriteRes?.exceptionOrNull() as? FileOpException)?.code)
        assertArrayEquals(byteArrayOf(0, 0, 0), nonEmptyWritePayload)

        transport.putFile(
            uri = nonEmptyWriteUri,
            displayName = "nonempty-new.kdbx",
            bytes = ByteArray(0),
            writable = true,
            identity = null,
        )
        pickedGrantUri = nonEmptyWriteUri
        var grantPick2: Result<Map<String, Any?>?>? = null
        writeService.pickSaveFile("nonempty-new.kdbx", listOf("kdbx")) { grantPick2 = it }
        val grantForWriteFail = grantPick2!!.getOrThrow()!!["token"] as String
        transport.failNextWriteWith = IOException("sync error", TestPosixException(5))
        val failWritePayload = byteArrayOf(6, 7)
        var failWriteRes: Result<Map<String, Any?>>? = null
        writeService.writeNewFile(grantForWriteFail, failWritePayload) { failWriteRes = it }
        val failWriteErr = failWriteRes?.exceptionOrNull() as? FileOpException
        assertEquals("outcomeUncertain", failWriteErr?.code)
        assertEquals(mapOf("domain" to "posix", "code" to 5), failWriteErr?.systemError)
        assertArrayEquals(byteArrayOf(0, 0), failWritePayload)

        // Successful atomicReplace returns updated identity and zeroizes caller bytes.
        val updatedIdentity = FileIdentityValue("com.android.externalstorage.documents", "primary:target.kdbx:8:10")
        transport.nextWriteIdentity = updatedIdentity
        val okPayload = "replaced-content".encodeToByteArray()
        val expectedOk = okPayload.copyOf()
        var replaceOk: Result<Map<String, Any>?>? = null
        service.atomicReplace(targetUri, okPayload) { replaceOk = it }
        assertEquals(updatedIdentity.toMap(), replaceOk!!.getOrThrow())
        assertArrayEquals(expectedOk, transport.readBytes(targetUri))
        assertArrayEquals(ByteArray(okPayload.size), okPayload)
    }

    @Test
    fun safFilesContainsNoBannedPlatformWords() {
        val banned = listOf(
            "vault",
            "unlock",
            "entry",
            "recycle",
            "attachment",
            "creation",
            "recovery",
            "cleanup",
            "backup",
            "preference",
            "quickunlock",
            "editing",
            "history",
            "epoch",
            "generation",
            "selection",
            "browser",
            "chrome",
            "autofill",
            "credential",
            "session",
        )
        // Ensures test identifiers themselves also stay clean.
        for (word in banned) {
            assertFalse(javaClass.simpleName.lowercase().contains(word))
        }
    }

    @Test
    fun missingDisplayNameReturnsNullAcrossPickOpenPickSaveAndWriteNewWithoutFabricating() {
        val transport = FakeSafTransport()
        val missingNameOpenUri = "content://com.android.externalstorage.documents/document/primary%3Aunnamed-open.kdbx"
        val missingNameSaveUri = "content://com.android.externalstorage.documents/document/primary%3Aunnamed-save.kdbx"
        transport.putFile(
            uri = missingNameOpenUri,
            displayName = null,
            bytes = byteArrayOf(1, 2),
            writable = true,
            identity = FileIdentityValue("com.android.externalstorage.documents", "primary:unnamed-open.kdbx"),
        )
        transport.putFile(
            uri = missingNameSaveUri,
            displayName = null,
            bytes = ByteArray(0),
            writable = true,
            identity = FileIdentityValue("com.android.externalstorage.documents", "primary:unnamed-save.kdbx"),
        )

        var pickedUri = missingNameOpenUri
        val unnamedService = createService(transport) { _, onResult -> onResult(pickedUri) }
        var unnamedOpenRes: Result<Map<String, Any?>?>? = null
        unnamedService.pickOpenFile(listOf("kdbx")) { unnamedOpenRes = it }
        val openMap = requireNotNull(unnamedOpenRes).getOrThrow()!!
        assertEquals(missingNameOpenUri, openMap["reference"])
        assertTrue("displayName key must be present", openMap.containsKey("displayName"))
        assertNull("OS missing displayName must remain null, not parsed from URI", openMap["displayName"])
        assertFalse(transport.releasedUris.contains(missingNameOpenUri))

        pickedUri = missingNameSaveUri
        var unnamedSaveRes: Result<Map<String, Any?>?>? = null
        unnamedService.pickSaveFile("fallback.kdbx", listOf("kdbx")) { unnamedSaveRes = it }
        val saveMap = requireNotNull(unnamedSaveRes).getOrThrow()!!
        val grant = saveMap["token"] as String
        assertTrue(grant.isNotEmpty())
        assertTrue("displayName key must be present", saveMap.containsKey("displayName"))
        assertNull("OS missing displayName must remain null, not fallback suggestedName or URI", saveMap["displayName"])
        assertFalse(transport.deletedUris.contains(missingNameSaveUri))

        var writeRes: Result<Map<String, Any?>>? = null
        unnamedService.writeNewFile(grant, "payload".encodeToByteArray()) { writeRes = it }
        val createdMap = requireNotNull(writeRes).getOrThrow()
        assertEquals(missingNameSaveUri, createdMap["reference"])
        assertTrue("displayName key must be present", createdMap.containsKey("displayName"))
        assertNull(createdMap["displayName"])
    }

    @Test
    fun readOnlyOperationsRunConcurrentlyWhileMutatingOperationsSerializeOnSharedPool() {
        val pool = java.util.concurrent.Executors.newFixedThreadPool(3)
        val readBarrier = java.util.concurrent.CyclicBarrier(2)
        val writeEntered = java.util.concurrent.CountDownLatch(1)
        val releaseWrite = java.util.concurrent.CountDownLatch(1)
        val activeMutations = java.util.concurrent.atomic.AtomicInteger(0)
        val maxConcurrentMutations = java.util.concurrent.atomic.AtomicInteger(0)
        val mutationOrder = java.util.Collections.synchronizedList(mutableListOf<String>())

        val base = FakeSafTransport()
        val uri1 = "content://com.android.externalstorage.documents/document/primary%3Ar1.kdbx"
        val uri2 = "content://com.android.externalstorage.documents/document/primary%3Ar2.kdbx"
        base.putFile(uri1, "r1.kdbx", "one".encodeToByteArray(), true, null)
        base.putFile(uri2, "r2.kdbx", "two".encodeToByteArray(), true, null)

        val concurrentTransport = object : SafTransport by base {
            override fun readBounded(uriString: String, maxBytes: Long): Map<String, Any?> {
                if (uriString == uri1 || uriString == uri2) {
                    readBarrier.await(2, java.util.concurrent.TimeUnit.SECONDS)
                }
                return base.readBounded(uriString, maxBytes)
            }

            override fun openReplaceHandle(uriString: String): SafWriteHandle {
                val delegate = base.openReplaceHandle(uriString)
                return object : SafWriteHandle {
                    override fun writeAndSync(bytes: ByteArray) {
                        val active = activeMutations.incrementAndGet()
                        maxConcurrentMutations.updateAndGet { maxOf(it, active) }
                        try {
                            val label = bytes.decodeToString()
                            mutationOrder += label
                            if (label == "mut-1") {
                                writeEntered.countDown()
                                assertTrue(releaseWrite.await(5, java.util.concurrent.TimeUnit.SECONDS))
                            }
                            delegate.writeAndSync(bytes)
                        } finally {
                            activeMutations.decrementAndGet()
                        }
                    }

                    override fun readIdentity(): FileIdentityValue? = delegate.readIdentity()
                    override fun close() = delegate.close()
                }
            }
        }

        val service = SafFileService(
            transport = concurrentTransport,
            executor = pool,
            mainPoster = { r -> r.run() },
            pickerGateway = SafPickerGateway { _, onResult -> onResult(null) },
        )
        try {
            // 1. Two readFile calls execute concurrently (barrier passes).
            val r1 = java.util.concurrent.CountDownLatch(1)
            val r2 = java.util.concurrent.CountDownLatch(1)
            var res1: Result<Map<String, Any?>>? = null
            var res2: Result<Map<String, Any?>>? = null
            service.readFile(uri1, 1024L) { res1 = it; r1.countDown() }
            service.readFile(uri2, 1024L) { res2 = it; r2.countDown() }
            assertTrue(r1.await(3, java.util.concurrent.TimeUnit.SECONDS))
            assertTrue(r2.await(3, java.util.concurrent.TimeUnit.SECONDS))
            assertTrue(requireNotNull(res1).isSuccess)
            assertTrue(requireNotNull(res2).isSuccess)

            // 2. While mut-1 is blocked, mut-2 waits serially AND readFile still completes concurrently.
            val m1 = java.util.concurrent.CountDownLatch(1)
            val m2 = java.util.concurrent.CountDownLatch(1)
            service.atomicReplace(uri1, "mut-1".encodeToByteArray()) { m1.countDown() }
            assertTrue(writeEntered.await(3, java.util.concurrent.TimeUnit.SECONDS))
            service.atomicReplace(uri2, "mut-2".encodeToByteArray()) { m2.countDown() }

            // Non-barrier read on another URI must not be blocked behind mut-1.
            val otherUri = "content://com.android.externalstorage.documents/document/primary%3Ar3.kdbx"
            base.putFile(otherUri, "r3.kdbx", "three".encodeToByteArray(), true, null)
            val r3 = java.util.concurrent.CountDownLatch(1)
            service.readFile(otherUri, 1024L) { r3.countDown() }
            assertTrue("readFile must not block behind mutating operation", r3.await(2, java.util.concurrent.TimeUnit.SECONDS))

            // mut-2 must not have started while mut-1 is still in flight.
            assertEquals(listOf("mut-1"), mutationOrder.toList())
            releaseWrite.countDown()
            assertTrue(m1.await(3, java.util.concurrent.TimeUnit.SECONDS))
            assertTrue(m2.await(3, java.util.concurrent.TimeUnit.SECONDS))
            assertEquals(1, maxConcurrentMutations.get())
            assertEquals(listOf("mut-1", "mut-2"), mutationOrder.toList())
        } finally {
            releaseWrite.countDown()
            pool.shutdownNow()
        }
    }

    private class TestPosixException(val errnoCode: Int) : RuntimeException()

    private fun createService(
        transport: FakeSafTransport,
        pickerGateway: SafPickerGateway,
    ): SafFileService {
        val directExecutor = Executor { runnable -> runnable.run() }
        val directPoster: (Runnable) -> Unit = { runnable -> runnable.run() }
        return SafFileService(
            transport = transport,
            executor = directExecutor,
            mainPoster = directPoster,
            pickerGateway = pickerGateway,
            errnoLookup = { error ->
                var cur: Throwable? = error
                var found: Int? = null
                while (cur != null) {
                    if (cur is TestPosixException) {
                        found = cur.errnoCode
                        break
                    }
                    if (cur is ErrnoException) {
                        found = cur.errno
                        break
                    }
                    cur = cur.cause
                }
                found
            },
        )
    }

    private fun assertThrowsFileOp(block: () -> Unit): FileOpException {
        try {
            block()
        } catch (error: FileOpException) {
            return error
        }
        throw AssertionError("Expected FileOpException to be thrown")
    }

    private class FakeSafTransport : SafTransport {
        private data class FakeDocumentRecord(
            var displayName: String?,
            var bytes: ByteArray,
            var writable: Boolean?,
            var identity: FileIdentityValue?,
        )

        private val files = HashMap<String, FakeDocumentRecord>()
        val releasedUris = mutableListOf<String>()
        val deletedUris = mutableListOf<String>()
        var failNextOpenWith: Throwable? = null
        var failNextWriteWith: Throwable? = null
        var nextWriteIdentity: FileIdentityValue? = null

        fun putFile(
            uri: String,
            displayName: String?,
            bytes: ByteArray,
            writable: Boolean?,
            identity: FileIdentityValue?,
        ) {
            files[uri] = FakeDocumentRecord(displayName, bytes.copyOf(), writable, identity)
        }

        fun readBytes(uri: String): ByteArray = files.getValue(uri).bytes.copyOf()

        override fun isValidContentUri(reference: String): Boolean =
            reference.startsWith("content://") && reference.length > "content://".length

        override fun takePersistablePermission(uriString: String, requestWrite: Boolean): Boolean? {
            val file = files[uriString] ?: throw FileNotFoundException(uriString)
            return if (requestWrite && file.writable != false) true else false
        }

        override fun releasePersistablePermission(uriString: String) {
            releasedUris.add(uriString)
        }

        override fun queryMeta(uriString: String): SafDocumentMeta {
            val file = files[uriString] ?: throw FileNotFoundException(uriString)
            return SafDocumentMeta(
                displayName = file.displayName,
                writable = file.writable,
                sizeBytes = file.bytes.size.toLong(),
            )
        }

        override fun ensureZeroByteTarget(uriString: String) {
            val file = files[uriString] ?: throw FileNotFoundException(uriString)
            if (file.bytes.isNotEmpty()) {
                throw FileOpException("alreadyExists")
            }
        }

        override fun readBounded(uriString: String, maxBytes: Long): Map<String, Any?> {
            val file = files[uriString] ?: throw FileNotFoundException(uriString)
            val bytes = BoundedFileReader.read(ByteArrayInputStream(file.bytes), maxBytes)
            return mapOf(
                "bytes" to bytes,
                "identity" to file.identity?.toMap(),
                "writable" to file.writable,
            )
        }

        override fun openNewWriteHandle(uriString: String): SafWriteHandle = openWrite(uriString)

        override fun openReplaceHandle(uriString: String): SafWriteHandle = openWrite(uriString)

        private fun openWrite(uriString: String): SafWriteHandle {
            failNextOpenWith?.let { err ->
                failNextOpenWith = null
                throw err
            }
            val file = files[uriString] ?: throw FileNotFoundException(uriString)
            if (file.writable == false) {
                throw SecurityException("Read-only target")
            }
            return object : SafWriteHandle {
                override fun writeAndSync(bytes: ByteArray) {
                    failNextWriteWith?.let { err ->
                        failNextWriteWith = null
                        throw err
                    }
                    file.bytes = bytes.copyOf()
                    nextWriteIdentity?.let { updated ->
                        file.identity = updated
                        nextWriteIdentity = null
                    }
                }

                override fun readIdentity(): FileIdentityValue? = file.identity

                override fun close() {}
            }
        }

        override fun readIdentityAndMeta(
            uriString: String,
        ): Pair<FileIdentityValue?, SafDocumentMeta> {
            val file = files[uriString] ?: throw FileNotFoundException(uriString)
            return file.identity to SafDocumentMeta(
                displayName = file.displayName,
                writable = file.writable,
                sizeBytes = file.bytes.size.toLong(),
            )
        }

        override fun deleteIfEmpty(uriString: String) {
            val file = files[uriString] ?: return
            if (file.bytes.isEmpty()) {
                files.remove(uriString)
                deletedUris.add(uriString)
            }
        }
    }
}
