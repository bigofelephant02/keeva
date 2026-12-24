package tech.taicheng.keeva

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.IntentSender
import android.os.Build
import android.os.CancellationSignal
import android.service.autofill.AutofillService
import android.service.autofill.Dataset
import android.service.autofill.Field
import android.service.autofill.FillCallback
import android.service.autofill.FillRequest
import android.service.autofill.FillResponse
import android.service.autofill.InlinePresentation
import android.service.autofill.Presentations
import android.service.autofill.SaveCallback
import android.service.autofill.SaveRequest
import android.view.View
import android.view.autofill.AutofillId
import android.widget.RemoteViews
import android.widget.inline.InlinePresentationSpec
import androidx.annotation.RequiresApi
import androidx.autofill.inline.UiVersions
import androidx.autofill.inline.v1.InlineSuggestionUi
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private object Api33AutofillDatasetBuilder {
    fun build(
        menuPresentation: RemoteViews,
        inlinePresentation: InlinePresentation?,
        authentication: IntentSender?,
        fieldIds: List<AutofillId>,
    ): Dataset {
        val presentations = Presentations.Builder().setMenuPresentation(menuPresentation)
        if (inlinePresentation != null) {
            presentations.setInlinePresentation(inlinePresentation)
        }
        val datasetBuilder = Dataset.Builder(presentations.build())
            .setAuthentication(authentication)
        for (id in fieldIds) {
            datasetBuilder.setField(id, Field.Builder().build())
        }
        return datasetBuilder.build()
    }
}

@Suppress("DEPRECATION")
internal fun buildLegacyAutofillDataset(
    menuPresentation: RemoteViews,
    inlinePresentation: InlinePresentation?,
    authentication: IntentSender?,
    fieldIds: List<AutofillId>,
): Dataset {
    val datasetBuilder = Dataset.Builder(menuPresentation)
    datasetBuilder.setAuthentication(authentication)
    if (inlinePresentation != null) {
        datasetBuilder.setInlinePresentation(inlinePresentation)
    }
    for (id in fieldIds) {
        datasetBuilder.setValue(id, null)
    }
    return datasetBuilder.build()
}

internal fun buildAutofillDataset(
    menuPresentation: RemoteViews,
    inlinePresentation: InlinePresentation?,
    authentication: IntentSender?,
    fieldIds: List<AutofillId>,
): Dataset = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
    Api33AutofillDatasetBuilder.build(
        menuPresentation = menuPresentation,
        inlinePresentation = inlinePresentation,
        authentication = authentication,
        fieldIds = fieldIds,
    )
} else {
    buildLegacyAutofillDataset(
        menuPresentation = menuPresentation,
        inlinePresentation = inlinePresentation,
        authentication = authentication,
        fieldIds = fieldIds,
    )
}

internal interface AutofillResponseBuilder<ID : Any, R> {
    fun string(resId: Int): String
    fun addDataset(
        title: String,
        subtitle: String,
        intentSpec: FillIntentSpec,
        fieldIds: List<ID>,
    )

    fun build(): R?
}

class KeevaAutofillService : AutofillService() {
    override fun onFillRequest(
        request: FillRequest,
        cancellationSignal: CancellationSignal,
        callback: FillCallback,
    ) {
        val mainPoster = try {
            defaultMainDispatcher()
        } catch (_: Throwable) {
            { runnable -> runnable.run() }
        }
        val completed = AtomicBoolean(false)

        fun complete(delivery: () -> Unit) {
            if (completed.compareAndSet(false, true)) {
                try {
                    delivery()
                } catch (_: Throwable) {
                    // FillCallback 已消费，不能重试或继续向调用线程传播异常。
                }
            }
        }

        fun completeOnMain(delivery: () -> Unit) {
            try {
                mainPoster { complete(delivery) }
            } catch (_: Throwable) {
                complete(delivery)
            }
        }

        fun completeFailure() = completeOnMain {
            callback.onFailure(AUTOFILL_FAILURE_MESSAGE)
        }

        try {
            cancellationSignal.setOnCancelListener {
                completeOnMain { callback.onSuccess(null) }
            }
            val structure = request.fillContexts.lastOrNull()?.structure
            if (cancellationSignal.isCanceled || structure == null) {
                completeOnMain { callback.onSuccess(null) }
                return
            }

            executeFillRequestAsync(
                queryExecutor = SystemAutofillNative.queryExecutor,
                mainPoster = mainPoster,
                prepareBackend = {
                    SystemAutofillNative.ensureLoaded(applicationContext)
                    AndroidPlatformHost.wakeNow()
                },
                parseForm = { AssistStructureParser.parse(structure) },
                backend = SystemAutofillNative,
                nowMsProvider = { System.currentTimeMillis() },
                isCancelled = { cancellationSignal.isCanceled || completed.get() },
                sinkFactory = { androidResponseBuilder(request) },
                deliver = { response ->
                    complete { callback.onSuccess(response) }
                },
                deliverFailure = { message ->
                    complete { callback.onFailure(message) }
                },
            )
        } catch (_: Throwable) {
            completeFailure()
        }
    }

    override fun onSaveRequest(request: SaveRequest, callback: SaveCallback) {
        // Read-only autofill: do not write credentials back to any KeePass database.
        callback.onSuccess()
    }

    internal fun <ID : Any, R> executeFillRequestAsync(
        queryExecutor: Executor,
        mainPoster: (Runnable) -> Unit,
        prepareBackend: () -> Unit,
        parseForm: () -> ParsedAutofillForm<ID>?,
        backend: SystemAutofillBackend,
        nowMsProvider: () -> Long,
        isCancelled: () -> Boolean,
        sinkFactory: () -> AutofillResponseBuilder<ID, R>,
        deliver: (R?) -> Unit,
        deliverFailure: (String) -> Unit,
    ) {
        val deliveryClaimed = AtomicBoolean(false)

        fun postOnMain(delivery: () -> Unit, fallback: () -> Unit) {
            if (!deliveryClaimed.compareAndSet(false, true)) return
            val invoked = AtomicBoolean(false)
            fun invokeOnce(block: () -> Unit) {
                if (invoked.compareAndSet(false, true)) {
                    try {
                        block()
                    } catch (_: Throwable) {
                        // 回调已经唯一发送尝试，不再重复调用。
                    }
                }
            }
            try {
                mainPoster { invokeOnce(delivery) }
            } catch (_: Throwable) {
                invokeOnce(fallback)
            }
        }

        fun postSuccess(response: R?) = postOnMain(
            delivery = { deliver(response) },
            fallback = { deliverFailure(AUTOFILL_FAILURE_MESSAGE) },
        )

        fun postFailure() = postOnMain(
            delivery = { deliverFailure(AUTOFILL_FAILURE_MESSAGE) },
            fallback = { deliverFailure(AUTOFILL_FAILURE_MESSAGE) },
        )

        try {
            queryExecutor.execute {
                try {
                    if (isCancelled()) {
                        postSuccess(null)
                        return@execute
                    }
                    prepareBackend()
                    val parsed = parseForm()
                    if (parsed == null) {
                        postSuccess(null)
                        return@execute
                    }
                    if (isCancelled()) {
                        postSuccess(null)
                        return@execute
                    }
                    val query = SystemFillQueryRequest(
                        appId = parsed.appId,
                        webDomain = parsed.webDomain,
                        webScheme = parsed.webScheme,
                        fieldSet = parsed.fieldSet,
                        requireUsernameAndPassword = false,
                    )
                    val queryResult = backend.query(query, nowMsProvider())
                    if (isCancelled()) {
                        postSuccess(null)
                        return@execute
                    }
                    postOnMain(
                        delivery = {
                            runCatching {
                                if (isCancelled()) {
                                    null
                                } else {
                                    buildResponseWith(
                                        parsed = parsed,
                                        result = queryResult,
                                        sink = sinkFactory(),
                                    )
                                }
                            }.fold(
                                onSuccess = { response -> deliver(response) },
                                onFailure = { deliverFailure(AUTOFILL_FAILURE_MESSAGE) },
                            )
                        },
                        fallback = { deliverFailure(AUTOFILL_FAILURE_MESSAGE) },
                    )
                } catch (_: Throwable) {
                    postFailure()
                }
            }
        } catch (_: Throwable) {
            postFailure()
        }
    }

    internal fun <ID : Any, R> fillWithBackend(
        backend: SystemAutofillBackend,
        parsed: ParsedAutofillForm<ID>,
        nowMs: Long,
        sink: AutofillResponseBuilder<ID, R>,
    ): R? {
        val query = SystemFillQueryRequest(
            appId = parsed.appId,
            webDomain = parsed.webDomain,
            webScheme = parsed.webScheme,
            fieldSet = parsed.fieldSet,
            requireUsernameAndPassword = false,
        )
        val result = backend.query(query, nowMs)
        return buildResponseWith(parsed = parsed, result = result, sink = sink)
    }

    internal fun <ID : Any, R> buildResponseWith(
        parsed: ParsedAutofillForm<ID>,
        result: SystemFillQueryResponse,
        sink: AutofillResponseBuilder<ID, R>,
    ): R? {
        val ids = listOfNotNull(parsed.usernameId, parsed.passwordId, parsed.otpId)
        when (result) {
            is SystemFillQueryResponse.Locked -> addLockedDataset(parsed, result, ids, sink)
            is SystemFillQueryResponse.Candidates -> addCandidateDatasets(parsed, result, ids, sink)
            SystemFillQueryResponse.InvalidRequest -> return null
        }
        return sink.build()
    }

    private fun <ID : Any, R> addLockedDataset(
        parsed: ParsedAutofillForm<ID>,
        result: SystemFillQueryResponse.Locked,
        ids: List<ID>,
        sink: AutofillResponseBuilder<ID, R>,
    ) {
        val subtitleRes = if (result.hasTargetVault) {
            R.string.autofill_unlock_subtitle_vault
        } else {
            R.string.autofill_unlock_subtitle_open
        }
        sink.addDataset(
            title = sink.string(R.string.autofill_unlock_title),
            subtitle = sink.string(subtitleRes),
            intentSpec = baseIntentSpec(
                targetActivity = AutofillActivity::class.java,
                parsed = parsed,
                targetLabel = null,
                entryToken = null,
            ),
            fieldIds = ids,
        )
    }

    private fun <ID : Any, R> addCandidateDatasets(
        parsed: ParsedAutofillForm<ID>,
        result: SystemFillQueryResponse.Candidates,
        ids: List<ID>,
        sink: AutofillResponseBuilder<ID, R>,
    ) {
        val fallbackTitle = sink.string(R.string.autofill_entry_fallback)
        for (item in result.items) {
            val targetClass = if (item.requiresConfirmation) {
                AutofillActivity::class.java
            } else {
                AutofillFastPathActivity::class.java
            }
            val title = item.primaryDisplay?.takeIf { it.isNotEmpty() } ?: fallbackTitle
            val subtitle = item.secondaryDisplay.orEmpty()
            sink.addDataset(
                title = title,
                subtitle = subtitle,
                intentSpec = baseIntentSpec(
                    targetActivity = targetClass,
                    parsed = parsed,
                    targetLabel = result.targetLabel,
                    entryToken = item.entryToken,
                ),
                fieldIds = ids,
            )
        }
        if (result.showAppSearch) {
            sink.addDataset(
                title = sink.string(R.string.autofill_search_action),
                subtitle = result.targetLabel,
                intentSpec = baseIntentSpec(
                    targetActivity = AutofillActivity::class.java,
                    parsed = parsed,
                    targetLabel = result.targetLabel,
                    entryToken = null,
                ),
                fieldIds = ids,
            )
        }
    }

    private fun androidResponseBuilder(request: FillRequest): AutofillResponseBuilder<AutofillId, FillResponse> {
        val specs = request.inlineSuggestionsRequest?.inlinePresentationSpecs.orEmpty()
        val maxInline = request.inlineSuggestionsRequest?.maxSuggestionCount ?: 0
        val builder = FillResponse.Builder()
        var datasetCount = 0
        var inlineIndex = 0
        return object : AutofillResponseBuilder<AutofillId, FillResponse> {
            override fun string(resId: Int): String = getString(resId)

            override fun addDataset(
                title: String,
                subtitle: String,
                intentSpec: FillIntentSpec,
                fieldIds: List<AutofillId>,
            ) {
                val pending = PendingIntent.getActivity(
                    this@KeevaAutofillService,
                    intentSpec.requestCode,
                    intentSpec.toIntent(this@KeevaAutofillService),
                    intentSpec.flags,
                )
                val remoteViews = buildMenuRemoteViews(title, subtitle)
                var inlinePresentation: InlinePresentation? = null
                if (inlineIndex < maxInline && specs.isNotEmpty()) {
                    val spec = specs[minOf(inlineIndex, specs.lastIndex)]
                    if (UiVersions.getVersions(spec.style).contains(UiVersions.INLINE_UI_VERSION_1)) {
                        inlinePresentation = buildInlinePresentation(pending, title, subtitle, spec)
                        inlineIndex++
                    }
                }
                builder.addDataset(
                    buildAutofillDataset(
                        menuPresentation = remoteViews,
                        inlinePresentation = inlinePresentation,
                        authentication = pending.intentSender,
                        fieldIds = fieldIds,
                    ),
                )
                datasetCount++
            }

            override fun build(): FillResponse? = if (datasetCount > 0) builder.build() else null
        }
    }

    @SuppressLint("RestrictedApi")
    private fun buildInlinePresentation(
        pending: PendingIntent,
        title: String,
        subtitle: String,
        spec: InlinePresentationSpec,
    ): InlinePresentation {
        val sliceBuilder = InlineSuggestionUi.newContentBuilder(pending).setTitle(title)
        if (subtitle.isNotEmpty()) {
            sliceBuilder.setSubtitle(subtitle)
        }
        return InlinePresentation(sliceBuilder.build().slice, spec, false)
    }

    private fun buildMenuRemoteViews(title: String, subtitle: String): RemoteViews {
        val views = RemoteViews(packageName, R.layout.autofill_dataset_item)
        views.setTextViewText(R.id.autofill_title, title)
        views.setTextViewText(R.id.autofill_subtitle, subtitle)
        views.setViewVisibility(
            R.id.autofill_subtitle,
            if (subtitle.isEmpty()) View.GONE else View.VISIBLE,
        )
        return views
    }

    private fun <ID : Any> baseIntentSpec(
        targetActivity: Class<*>,
        parsed: ParsedAutofillForm<ID>,
        targetLabel: String?,
        entryToken: String?,
    ): FillIntentSpec {
        val requestCode = nextRequestCode()
        return FillIntentSpec(
            targetActivity = targetActivity,
            requestCode = requestCode,
            flags = PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE,
            action = FillPendingIntentAllocator.intentAction(requestCode),
            identifier = FillPendingIntentAllocator.intentIdentifier(requestCode),
            mode = AutofillIntentContract.MODE_AUTOFILL,
            appId = parsed.appId,
            webDomain = parsed.webDomain,
            webScheme = parsed.webScheme,
            fieldSet = parsed.fieldSet.wire,
            requireUsernameAndPassword = false,
            targetLabel = targetLabel,
            entryToken = entryToken,
            usernameId = parsed.usernameId as? AutofillId,
            passwordId = parsed.passwordId as? AutofillId,
            otpId = parsed.otpId as? AutofillId,
        )
    }

    companion object {
        internal const val AUTOFILL_FAILURE_MESSAGE = "Keeva 无法完成自动填充请求"

        internal fun nextRequestCode(): Int = FillPendingIntentAllocator.nextRequestCode()
    }
}
