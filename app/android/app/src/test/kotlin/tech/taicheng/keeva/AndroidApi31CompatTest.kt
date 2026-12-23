package tech.taicheng.keeva

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks
import android.content.ContextWrapper
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.content.pm.ServiceInfo
import android.os.Parcelable
import android.widget.RemoteViews
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidApi31CompatTest {
    private class RecordingContext : ContextWrapper(null) {
        val registeredReceivers = mutableListOf<Pair<BroadcastReceiver?, IntentFilter?>>()
        val unregisteredReceivers = mutableListOf<BroadcastReceiver?>()
        val registeredCallbacks = mutableListOf<ComponentCallbacks>()
        val unregisteredCallbacks = mutableListOf<ComponentCallbacks>()

        override fun registerReceiver(receiver: BroadcastReceiver?, filter: IntentFilter?): Intent? {
            registeredReceivers += receiver to filter
            return null
        }

        override fun registerReceiver(
            receiver: BroadcastReceiver?,
            filter: IntentFilter?,
            flags: Int,
        ): Intent? {
            throw AssertionError("API 33 registerReceiver flags overload must not run on API < 33")
        }

        override fun unregisterReceiver(receiver: BroadcastReceiver?) {
            unregisteredReceivers += receiver
        }

        override fun registerComponentCallbacks(callback: ComponentCallbacks) {
            registeredCallbacks += callback
        }

        override fun unregisterComponentCallbacks(callback: ComponentCallbacks) {
            unregisteredCallbacks += callback
        }
    }

    private class LegacyIntent(
        private val strings: Map<String, String?> = emptyMap(),
        private val parcelables: Map<String, Parcelable?> = emptyMap(),
    ) : Intent() {
        val legacyParcelableKeys = mutableListOf<String>()

        override fun getStringExtra(name: String?): String? = strings[name]

        @Suppress("OVERRIDE_DEPRECATION")
        override fun <T : Parcelable?> getParcelableExtra(name: String?): T? {
            if (name != null) legacyParcelableKeys += name
            @Suppress("UNCHECKED_CAST")
            return parcelables[name] as T?
        }

        override fun <T : Any?> getParcelableExtra(name: String?, clazz: Class<T>): T? {
            throw AssertionError("API 33 getParcelableExtra(String, Class) must not run on API < 33")
        }
    }

    @Test
    fun systemEventMonitorUsesTwoArgRegisterReceiverOnApiBelow33AndUnregistersOnClose() {
        val context = RecordingContext()
        val events = mutableListOf<String>()
        val monitor = SystemEventMonitor(context) { events += it }

        assertEquals(1, context.registeredReceivers.size)
        val receiver = requireNotNull(context.registeredReceivers.single().first)

        receiver.onReceive(context, object : Intent() {
            override fun getAction(): String = ACTION_SCREEN_OFF
        })
        receiver.onReceive(context, object : Intent() {
            override fun getAction(): String = ACTION_SCREEN_ON
        })
        assertEquals(listOf("screenLocked", "didWake"), events)

        monitor.close()
        assertEquals(listOf<BroadcastReceiver?>(receiver), context.unregisteredReceivers)
    }

    @Test
    fun cacheSignalRegistrarUsesTwoArgRegisterReceiverOnApiBelow33AndUnregistersAll() {
        val context = RecordingContext()
        var screenOffCount = 0
        val callbacks = object : CacheSystemCallbacks {
            override fun onTrimMemory(level: Int) = Unit
            override fun onLowMemory() = Unit
            override fun onScreenOff() {
                screenOffCount += 1
            }
        }
        val registrar = AndroidCacheSystemSignalRegistrar(context)
        registrar.register(callbacks)

        assertEquals(1, context.registeredCallbacks.size)
        assertEquals(1, context.registeredReceivers.size)
        val receiver = requireNotNull(context.registeredReceivers.single().first)

        receiver.onReceive(context, object : Intent() {
            override fun getAction(): String = ACTION_SCREEN_OFF
        })
        assertEquals(1, screenOffCount)

        registrar.unregister()
        assertEquals(listOf<BroadcastReceiver?>(receiver), context.unregisteredReceivers)
        assertEquals(context.registeredCallbacks, context.unregisteredCallbacks)
    }

    @Test
    fun clipboardSensitiveExtraUsesCompatKeyOnApiBelow33() {
        assertEquals(EXTRA_IS_SENSITIVE_COMPAT, sensitiveClipExtraKey())
        assertEquals("android.content.extra.IS_SENSITIVE", sensitiveClipExtraKey())
    }

    @Test
    fun autofillIntentContractUsesLegacyParcelableExtractionAndHandlesWrongTypeSafely() {
        val wrongTypeIntent = LegacyIntent(
            strings = mapOf(AutofillIntentContract.EXTRA_MODE to AutofillIntentContract.MODE_AUTOFILL),
            parcelables = mapOf(AutofillIntentContract.EXTRA_USERNAME_ID to Intent()),
        )

        assertNull(AutofillIntentContract.getAutofillIdExtra(wrongTypeIntent, AutofillIntentContract.EXTRA_USERNAME_ID))
        assertEquals(listOf(AutofillIntentContract.EXTRA_USERNAME_ID), wrongTypeIntent.legacyParcelableKeys)

        val pendingMap = requireNotNull(AutofillIntentContract.toPendingMap(wrongTypeIntent))
        assertEquals(AutofillIntentContract.MODE_AUTOFILL, pendingMap["mode"])

        val result = AutofillIntentContract.buildSuccessResultIntent(
            sourceIntent = wrongTypeIntent,
            username = "alice",
            password = "synthetic-password",
            totp = null,
        )
        assertNull(result)
        assertEquals(
            listOf(
                AutofillIntentContract.EXTRA_USERNAME_ID,
                AutofillIntentContract.EXTRA_USERNAME_ID,
                AutofillIntentContract.EXTRA_PASSWORD_ID,
                AutofillIntentContract.EXTRA_OTP_ID,
            ),
            wrongTypeIntent.legacyParcelableKeys,
        )
    }

    @Test
    fun legacyAutofillDatasetBuilderRunsWithoutApi33Classes() {
        val result = runCatching {
            buildAutofillDataset(
                menuPresentation = RemoteViews("tech.taicheng.keeva", R.layout.autofill_dataset_item),
                inlinePresentation = null,
                authentication = null,
                fieldIds = emptyList(),
            )
        }
        // Under unitTests.isReturnDefaultValues, Android's stub Dataset.Builder.build() returns
        // null, triggering Kotlin's @NonNull check on the return value once the legacy builder
        // completes without touching API 33 Presentations or Field classes.
        val error = result.exceptionOrNull()
        if (error != null) {
            assertTrue(
                "Expected Android stub Dataset.Builder.build() null check, got: $error",
                error is NullPointerException && error.message == "build(...) must not be null",
            )
        }
    }

    @Test
    fun customTabsSystemUsesLegacyIntFlagQueries() {
        val capturedActivityFlags = mutableListOf<Int>()
        val capturedServiceFlags = mutableListOf<Int>()
        val serviceResolve = ResolveInfo().apply {
            serviceInfo = ServiceInfo().apply {
                packageName = "synthetic.customtabs"
            }
        }
        val systemWithHandler = AndroidCustomTabsSystem(
            activity = Activity(),
            queryActivities = { _, flags ->
                capturedActivityFlags += flags
                listOf(ResolveInfo())
            },
            queryServices = { _, flags ->
                capturedServiceFlags += flags
                listOf(serviceResolve)
            },
        )
        assertTrue(systemWithHandler.handlesCallbackScheme("keeva"))
        assertEquals(listOf(PackageManager.MATCH_DEFAULT_ONLY), capturedActivityFlags)
        assertEquals(listOf("synthetic.customtabs"), systemWithHandler.candidatePackages())
        assertEquals(listOf(0), capturedServiceFlags)

        val systemWithoutHandler = AndroidCustomTabsSystem(
            activity = Activity(),
            queryActivities = { _, flags ->
                capturedActivityFlags += flags
                emptyList()
            },
            queryServices = { _, flags ->
                capturedServiceFlags += flags
                emptyList()
            },
        )
        assertFalse(systemWithoutHandler.handlesCallbackScheme("keeva"))
    }

    @Test
    fun api31BaselineAndApi34PasskeyGuardAreDeclaredAndCoreClassesLoad() {
        val appDir = File(requireNotNull(System.getProperty("user.dir")))
        val gradle = File(appDir, "build.gradle.kts").readText()
        val credService = File(
            appDir,
            "src/main/kotlin/tech/taicheng/keeva/KeevaCredentialProviderService.kt",
        ).readText()
        val manifest = File(appDir, "src/main/AndroidManifest.xml").readText()
        val boolsDefault = File(appDir, "src/main/res/values/bools.xml").readText()
        val boolsV34 = File(appDir, "src/main/res/values-v34/bools.xml").readText()
        assertTrue(gradle.contains("minSdk = 31"))
        assertTrue(credService.contains("@RequiresApi(34)"))
        assertTrue(manifest.contains("""android:enabled="@bool/enable_credential_provider_service""""))
        assertTrue(boolsDefault.contains("""<bool name="enable_credential_provider_service">false</bool>"""))
        assertTrue(boolsV34.contains("""<bool name="enable_credential_provider_service">true</bool>"""))

        val loaded = listOf(
            AutofillActivity::class.java,
            AutofillFastPathActivity::class.java,
            AutofillIntentContract::class.java,
            KeevaAutofillService::class.java,
            AndroidBroadcastRegistrar::class.java,
            AndroidCacheSystemSignalRegistrar::class.java,
            AndroidClipboardDriver::class.java,
            AndroidCustomTabsSystem::class.java,
        )
        assertEquals(8, loaded.size)
    }
}
