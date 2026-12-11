package tech.taicheng.keelune

import android.content.Context
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CompletionException
import java.util.concurrent.Executor
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future

/**
 * Single-flight native library + TLS verifier initializer.
 * Allows `MainActivity` to start loading off the main thread while first native callers
 * idempotently await the same initialization work.
 */
internal class NativeLibraryLoader(
    private val loadLibrary: (String) -> Unit,
    private val initTls: (Context) -> Unit,
    private val executor: Executor,
) {
    private val stateLock = Any()
    private val initLock = Any()

    @Volatile
    private var loaded = false

    @Volatile
    private var tlsReady = false

    private var pendingContext: Context? = null
    private var inFlight: CompletableFuture<Unit>? = null

    fun preloadAsync(context: Context? = null): Future<Unit> {
        val appCtx = safeApplicationContext(context)
        val futureToRun: CompletableFuture<Unit>
        synchronized(stateLock) {
            if (appCtx != null && !tlsReady) {
                pendingContext = appCtx
            }
            if (loaded && (tlsReady || pendingContext == null)) {
                return CompletableFuture.completedFuture(Unit)
            }
            inFlight?.let { return it }
            futureToRun = CompletableFuture()
            inFlight = futureToRun
        }
        try {
            executor.execute {
                try {
                    drainPendingInit()
                    futureToRun.complete(Unit)
                } catch (t: Throwable) {
                    futureToRun.completeExceptionally(t)
                } finally {
                    synchronized(stateLock) {
                        if (inFlight === futureToRun) {
                            inFlight = null
                        }
                    }
                }
            }
        } catch (t: Throwable) {
            synchronized(stateLock) {
                if (inFlight === futureToRun) {
                    inFlight = null
                }
            }
            futureToRun.completeExceptionally(t)
        }
        return futureToRun
    }

    fun ensureLoaded(context: Context? = null) {
        val appCtx = safeApplicationContext(context)
        if (loaded && (appCtx == null || tlsReady)) return

        val active = synchronized(stateLock) {
            if (appCtx != null && !tlsReady) {
                pendingContext = appCtx
            }
            inFlight
        }
        if (active != null) {
            try {
                active.join()
            } catch (error: CompletionException) {
                throw error.cause ?: error
            }
        }
        drainPendingInit(appCtx)
    }

    private fun drainPendingInit(explicitContext: Context? = null) {
        synchronized(initLock) {
            if (!loaded) {
                loadLibrary(LIBRARY_NAME)
                loaded = true
            }
            while (!tlsReady) {
                val ctx = synchronized(stateLock) {
                    explicitContext ?: pendingContext
                } ?: break
                initTls(ctx)
                tlsReady = true
                synchronized(stateLock) {
                    pendingContext = null
                }
            }
        }
    }

    private fun safeApplicationContext(context: Context?): Context? {
        if (context == null) return null
        return context.applicationContext ?: context
    }

    companion object {
        const val LIBRARY_NAME = "keelune_facade"
    }
}

object SystemAutofillNative : SystemAutofillBackend {
    private val initExecutor: ExecutorService by lazy {
        Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "keelune-jni-init").apply { isDaemon = true }
        }
    }

    val queryExecutor: ExecutorService by lazy {
        Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "keelune-jni-query").apply {
                isDaemon = true
                priority = Thread.NORM_PRIORITY
            }
        }
    }

    /** Dedicated high-priority executor so `completeFill` / fast-path release never waits behind queries. */
    val fillExecutor: ExecutorService by lazy {
        Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "keelune-jni-fill").apply {
                isDaemon = true
                priority = Thread.MAX_PRIORITY
            }
        }
    }

    val backgroundExecutor: ExecutorService
        get() = queryExecutor

    private val loader: NativeLibraryLoader by lazy {
        NativeLibraryLoader(
            loadLibrary = { name -> System.loadLibrary(name) },
            initTls = { ctx -> nativeInitTlsVerifier(ctx) },
            executor = initExecutor,
        )
    }

    fun preloadAsync(context: Context? = null): Future<Unit> = loader.preloadAsync(context)

    fun ensureLoaded(context: Context? = null) = loader.ensureLoaded(context)

    override fun privilegedBrowserAllowlist(): String {
        ensureLoaded()
        return nativePrivilegedBrowserAllowlist()
    }

    override fun classifyAssist(
        packageName: String,
        nodes: List<RawAssistNode>,
    ): SystemClassifyAssistResponse {
        ensureLoaded()
        val raw = nativeClassifyAssist(SystemAutofillProtocol.encodeClassifyAssistJson(packageName, nodes))
        return SystemAutofillProtocol.decodeClassifyAssistResponse(raw)
    }

    override fun query(request: SystemFillQueryRequest, nowMs: Long): SystemFillQueryResponse {
        ensureLoaded()
        val raw = nativeQuery(SystemAutofillProtocol.encodeQueryJson(request), nowMs)
        return SystemAutofillProtocol.decodeQueryResponse(raw)
    }

    override fun confirm(entryToken: String, nowMs: Long): SystemFillConfirmResponse {
        ensureLoaded()
        val raw = nativeConfirm(entryToken, nowMs)
        return SystemAutofillProtocol.decodeConfirmResponse(raw)
    }

    override fun release(
        entryToken: String,
        confirmationToken: String?,
        nowMs: Long,
    ): SystemFillReleaseResponse {
        ensureLoaded()
        val raw = nativeRelease(entryToken, confirmationToken, nowMs)
        return SystemAutofillProtocol.decodeReleaseResponse(raw)
    }

    override fun clear() {
        ensureLoaded()
        nativeClear()
    }

    fun probeLumaQrPresence(
        luma: ByteArray,
        width: Int,
        height: Int,
        rowStride: Int,
    ): Boolean {
        ensureLoaded()
        return nativeProbeLumaQrPresence(luma, width, height, rowStride)
    }

    @JvmStatic
    external fun nativeInitTlsVerifier(context: Context)

    @JvmStatic
    external fun nativePrivilegedBrowserAllowlist(): String

    @JvmStatic
    external fun nativeClassifyAssist(queryJson: String): String

    @JvmStatic
    external fun nativeQuery(queryJson: String, nowMs: Long): String

    @JvmStatic
    external fun nativeConfirm(entryToken: String, nowMs: Long): String

    @JvmStatic
    external fun nativeRelease(entryToken: String, confirmationToken: String?, nowMs: Long): String

    @JvmStatic
    external fun nativeClear()

    @JvmStatic
    external fun nativeProbeLumaQrPresence(
        luma: ByteArray,
        width: Int,
        height: Int,
        rowStride: Int,
    ): Boolean
}
