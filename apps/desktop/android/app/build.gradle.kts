plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.keeplune.android"
    compileSdk = 37
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.keeplune.android"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        ndk { abiFilters += listOf("arm64-v8a") }
        minSdk = 26
        targetSdk = 37
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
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

// Build the shared Rust implementation incrementally; never package a stale bridge.
val rustRoot = rootProject.projectDir.parentFile.parentFile.parentFile
val rustAndroid by tasks.registering(Exec::class) {
    workingDir = rustRoot
    commandLine("sh", File(rustRoot, "scripts/build_android_core.sh").path)
    inputs.files(fileTree(File(rustRoot, "crates")) { include("**/*.rs", "**/Cargo.toml") })
    inputs.files(File(rustRoot, "Cargo.toml"), File(rustRoot, "Cargo.lock"), File(rustRoot, "scripts/build_android_core.sh"))
    outputs.file(file("src/main/jniLibs/arm64-v8a/libvault_native.so"))
}
tasks.named("preBuild") { dependsOn(rustAndroid) }
