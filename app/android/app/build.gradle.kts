import org.gradle.api.GradleException
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

fun loadDotenv(envFile: File): Map<String, String> = buildMap {
    if (envFile.isFile) {
        envFile.readLines().forEach { rawLine ->
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("#")) return@forEach
            val idx = line.indexOf('=')
            if (idx <= 0) return@forEach
            val key = line.substring(0, idx).trim()
            var value = line.substring(idx + 1).trim()
            if ((value.startsWith("\"") && value.endsWith("\"") && value.length >= 2) ||
                (value.startsWith("'") && value.endsWith("'") && value.length >= 2)
            ) {
                value = value.substring(1, value.length - 1)
            }
            put(key, value)
        }
    }
}

val signingEnvValues: Map<String, String> = loadDotenv(rootProject.file("../../.signing.env"))
val dotenvValues: Map<String, String> = loadDotenv(rootProject.file("../../.env"))

val signingPlaceholders = setOf(
    "CHANGE_ME",
    "YOUR_KEYSTORE_PATH_HERE",
    "YOUR_STORE_PASSWORD_HERE",
    "YOUR_KEY_ALIAS_HERE",
    "YOUR_KEY_PASSWORD_HERE",
)

fun signingProp(propKey: String, envKey: String): String? =
    (System.getenv(envKey)?.trim()?.takeIf { it.isNotEmpty() }
        ?: signingEnvValues[envKey]?.trim()?.takeIf { it.isNotEmpty() }
        ?: keystoreProperties.getProperty(propKey)?.trim()?.takeIf { it.isNotEmpty() }
        ?: dotenvValues[envKey]?.trim()?.takeIf { it.isNotEmpty() })
        ?.takeUnless { it in signingPlaceholders }

fun expandHomePath(path: String): String =
    if (path == "~") {
        System.getProperty("user.home")
    } else if (path.startsWith("~/")) {
        "${System.getProperty("user.home")}/${path.removePrefix("~/")}"
    } else {
        path
    }

val releaseStoreFilePath = signingProp("storeFile", "KEELUNE_ANDROID_STORE_FILE")?.let(::expandHomePath)
val releaseStorePassword = signingProp("storePassword", "KEELUNE_ANDROID_STORE_PASSWORD")
val releaseKeyAlias = signingProp("keyAlias", "KEELUNE_ANDROID_KEY_ALIAS")
val releaseKeyPassword = signingProp("keyPassword", "KEELUNE_ANDROID_KEY_PASSWORD")
val hasReleaseSigning =
    releaseStoreFilePath != null &&
        releaseStorePassword != null &&
        releaseKeyAlias != null &&
        releaseKeyPassword != null &&
        file(releaseStoreFilePath).isFile

gradle.taskGraph.whenReady {
    val buildingRelease =
        allTasks.any { task ->
            val name = task.name
            name.contains("Release") &&
                (name.contains("Assemble") ||
                    name.contains("Bundle") ||
                    name.contains("Package") ||
                    name.contains("Lint"))
        }
    if (buildingRelease && !hasReleaseSigning) {
        throw GradleException(
            "Android Release signing is not configured. Configure KEELUNE_ANDROID_* in " +
                ".signing.env (see .signing.env.example), or run tools/android/setup_signing.sh.",
        )
    }
}

android {
    namespace = "tech.taicheng.keelune"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "tech.taicheng.keelune"
        minSdk = 34
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            abiFilters += "arm64-v8a"
        }

        manifestPlaceholders["webAuthCallbackScheme"] = "keelune"
    }

    packaging {
        jniLibs {
            excludes += listOf(
                "lib/armeabi/**",
                "lib/armeabi-v7a/**",
                "lib/x86/**",
                "lib/x86_64/**",
                "lib/riscv64/**",
            )
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseStoreFilePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            proguardFile("proguard-rules.pro")
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.activity:activity-ktx:1.9.3")
    implementation("androidx.autofill:autofill:1.1.0")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.browser:browser:1.8.0")
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.camera:camera-core:1.4.2")
    implementation("androidx.camera:camera-camera2:1.4.2")
    implementation("androidx.camera:camera-lifecycle:1.4.2")
    implementation("androidx.camera:camera-view:1.4.2")
    implementation("org.rustls:rustls-platform-verifier:0.2.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
