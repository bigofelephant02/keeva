package tech.taicheng.keeva

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import java.util.concurrent.Executor

internal object AutofillFastPathRunner {
    fun execute(
        entryToken: String?,
        confirmationToken: String?,
        fillExecutor: Executor,
        mainPoster: (Runnable) -> Unit,
        prepareBackend: () -> Unit,
        backend: SystemAutofillBackend,
        nowMsProvider: () -> Long,
        isActivityGone: () -> Boolean,
        buildResultIntent: (SystemFillReleaseResponse.Released) -> Intent?,
        onSuccess: (Intent) -> Unit,
        onFallback: () -> Unit,
    ) {
        if (entryToken.isNullOrEmpty()) {
            mainPoster {
                if (!isActivityGone()) onFallback()
            }
            return
        }
        try {
            fillExecutor.execute {
                val release = try {
                    prepareBackend()
                    backend.release(
                        entryToken = entryToken,
                        confirmationToken = confirmationToken,
                        nowMs = nowMsProvider(),
                    )
                } catch (_: Throwable) {
                    null
                }
                mainPoster {
                    if (isActivityGone()) return@mainPoster
                    if (release is SystemFillReleaseResponse.Released) {
                        val resultIntent = buildResultIntent(release)
                        if (resultIntent != null) {
                            onSuccess(resultIntent)
                            return@mainPoster
                        }
                    }
                    onFallback()
                }
            }
        } catch (_: Throwable) {
            mainPoster {
                if (!isActivityGone()) onFallback()
            }
        }
    }
}

class AutofillFastPathActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowSecurity.applySecureFlag(this)

        val token = intent.getStringExtra(AutofillIntentContract.EXTRA_ENTRY_TOKEN)
        val confirmationToken = intent.getStringExtra(AutofillIntentContract.EXTRA_CONFIRMATION_TOKEN)
        val sourceIntent = Intent(intent)
        if (sourceIntent.getStringExtra(AutofillIntentContract.EXTRA_MODE) ==
            AutofillIntentContract.MODE_PASSKEY_ASSERT
        ) {
            runPasskeyFastPath(
                token = token,
                confirmationToken = confirmationToken,
            )
            return
        }
        AutofillFastPathRunner.execute(
            entryToken = token,
            confirmationToken = confirmationToken,
            fillExecutor = SystemAutofillNative.fillExecutor,
            mainPoster = defaultMainDispatcher(),
            prepareBackend = { SystemAutofillNative.ensureLoaded(applicationContext) },
            backend = SystemAutofillNative,
            nowMsProvider = { System.currentTimeMillis() },
            isActivityGone = { isFinishing || isDestroyed },
            buildResultIntent = { release ->
                AutofillIntentContract.buildSuccessResultIntent(
                    sourceIntent = sourceIntent,
                    username = release.username,
                    password = release.password,
                    totp = release.totp,
                )
            },
            onSuccess = { resultIntent ->
                setResult(RESULT_OK, resultIntent)
                finish()
            },
            onFallback = ::launchAutofillFallback,
        )
    }

    private fun runPasskeyFastPath(
        token: String?,
        confirmationToken: String?,
    ) {
        if (token.isNullOrEmpty()) {
            launchAutofillFallback()
            return
        }
        val mainPoster = defaultMainDispatcher()
        try {
            SystemAutofillNative.fillExecutor.execute {
                val response = try {
                    SystemAutofillNative.ensureLoaded(applicationContext)
                    SystemAutofillNative.passkeySignAssert(
                        token = token,
                        confirmationToken = confirmationToken,
                        nowMs = System.currentTimeMillis(),
                    )
                } catch (_: Throwable) {
                    null
                }
                mainPoster {
                    if (isFinishing || isDestroyed) return@mainPoster
                    if (response is PasskeySignAssertResponse.Signed) {
                        val resultIntent = AutofillIntentContract.buildPasskeyAssertResult(
                            response.authenticationResponseJson,
                        )
                        if (resultIntent != null) {
                            setResult(RESULT_OK, resultIntent)
                            finish()
                            return@mainPoster
                        }
                    }
                    launchAutofillFallback()
                }
            }
        } catch (_: Throwable) {
            mainPoster {
                if (!isFinishing && !isDestroyed) launchAutofillFallback()
            }
        }
    }

    private fun launchAutofillFallback() {
        val fallback = Intent(this, AutofillActivity::class.java).apply {
            intent.extras?.let(::putExtras)
            addFlags(Intent.FLAG_ACTIVITY_FORWARD_RESULT)
        }
        startActivity(fallback)
        finish()
    }
}
