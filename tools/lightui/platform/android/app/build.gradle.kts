plugins { id("com.android.application"); id("org.jetbrains.kotlin.android") }
android {
  namespace = "dev.lightui.sample"
  sourceSets.getByName("main").assets.srcDirs(file("../../../assets"))
  compileSdk = 35
  ndkVersion = "28.2.13676358"
  compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
  defaultConfig { applicationId = "dev.lightui.sample"; minSdk = 26; targetSdk = 35; versionCode = 1; versionName = "0.1"; externalNativeBuild { cmake { cppFlags += "-std=c++20"; arguments += listOf("-DSKIA_ROOT=${project.findProperty("skiaRoot") ?: ""}", "-DSKIA_LIB_DIR=${project.findProperty("skiaLibDir") ?: ""}") } } }
  externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt") } }
  buildTypes { getByName("release") { signingConfig = signingConfigs.getByName("debug") } }
}
