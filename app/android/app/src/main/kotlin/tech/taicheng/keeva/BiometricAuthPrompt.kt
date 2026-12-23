package tech.taicheng.keeva

import android.content.Context
import android.content.pm.PackageManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher

internal sealed interface BiometricAuthResult {
    data class Succeeded(val cipher: Cipher) : BiometricAuthResult
    data class Failed(
        val code: String,
        val systemError: Map<String, Any>? = null,
    ) : BiometricAuthResult
}

internal fun interface BiometricAuthHandle {
    fun cancel()
}

internal interface BiometricAuthenticator {
    fun capability(): String
    fun authenticate(
        prompt: String,
        negativeButtonText: String,
        cipher: Cipher,
        callback: (BiometricAuthResult) -> Unit,
    ): BiometricAuthHandle
}

internal class AndroidBiometricAuthenticator(
    private val context: Context,
    private val activityProvider: () -> FragmentActivity?,
) : BiometricAuthenticator {
    constructor(activity: FragmentActivity) : this(
        context = activity.applicationContext,
        activityProvider = { activity },
    )

    override fun capability(): String {
        val manager = BiometricManager.from(context)
        val status = manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        if (status != BiometricManager.BIOMETRIC_SUCCESS) {
            return "unavailable"
        }
        val pm = context.packageManager
        val hasFingerprint = pm.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        val hasFace = pm.hasSystemFeature(PackageManager.FEATURE_FACE)
        return mapCapabilityFeatures(hasFingerprint = hasFingerprint, hasFace = hasFace)
    }

    override fun authenticate(
        prompt: String,
        negativeButtonText: String,
        cipher: Cipher,
        callback: (BiometricAuthResult) -> Unit,
    ): BiometricAuthHandle {
        val activity = activityProvider()?.takeUnless { it.isFinishing || it.isDestroyed }
        if (activity == null) {
            callback(BiometricAuthResult.Failed("unavailable"))
            return BiometricAuthHandle {}
        }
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
                callback(
                    BiometricAuthResult.Failed(
                        code = mapBiometricError(errorCode),
                        systemError = biometricSystemError(errorCode),
                    ),
                )
            }
        }
        val activePrompt: BiometricPrompt? = try {
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle(prompt)
                .setNegativeButtonText(negativeButtonText)
                .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                .build()
            val biometricPrompt = BiometricPrompt(activity, executor, promptCallback)
            biometricPrompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
            biometricPrompt
        } catch (t: Throwable) {
            if (completed.compareAndSet(false, true)) {
                callback(
                    BiometricAuthResult.Failed(
                        code = "failed",
                        systemError = AndroidKeyStoreBackend.mapUnexpectedSystemError(t),
                    ),
                )
            }
            null
        }
        val cancelled = AtomicBoolean(false)
        return BiometricAuthHandle {
            if (cancelled.compareAndSet(false, true) && activePrompt != null && !completed.get()) {
                runCatching { activePrompt.cancelAuthentication() }
            }
        }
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

        internal fun biometricSystemError(errorCode: Int): Map<String, Any> = mapOf(
            "domain" to AndroidSecureStore.DOMAIN_ANDROID_BIOMETRIC,
            "code" to errorCode,
        )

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
