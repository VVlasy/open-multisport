import java.util.Properties

plugins {
    alias(libs.plugins.androidApplication)
    alias(libs.plugins.kotlinAndroid)
    alias(libs.plugins.composeCompiler)
}

// Play needs a version code that never repeats and, because the watch app
// shares the application id, one that can never collide with the phone's. CI
// sets OM_BUILD_NUMBER (offset + run number, as the TestFlight workflow does);
// local builds fall back to 1. The two modules read it on independent scales.
val buildNumber = (System.getenv("OM_BUILD_NUMBER") ?: "1").toInt()

// Upload-key signing, only when the keystore is at hand (scripts/play-bundles.sh
// and the Google Play workflow set it). Without it a release build signs with
// the debug key so it still installs locally; Play refuses that, by design.
val uploadKeystore = System.getenv("OM_UPLOAD_KEYSTORE")?.let { file(it) }?.takeIf { it.exists() }

// The product name comes from brand.properties at the repository root - the
// one place it lives - and lands in the resources as app_name (under the
// icon) and app_title (in sentences). See that file for what is and is not
// renamed by it.
val brand = Properties().apply { rootProject.file("brand.properties").inputStream().use { load(it) } }

android {
    namespace = "app.openmultisport.wear"
    compileSdk = libs.versions.androidCompileSdk.get().toInt()

    defaultConfig {
        // Must match the phone app so the Data Layer pairs them.
        applicationId = "app.openmultisport.android"
        minSdk = libs.versions.androidMinSdkWear.get().toInt()
        targetSdk = libs.versions.androidTargetSdk.get().toInt()
        versionCode = 1_000_000 + buildNumber
        versionName = "1.3"

        resValue("string", "app_name", brand.getProperty("brand.displayName"))
        resValue("string", "app_title", brand.getProperty("brand.name"))
    }

    signingConfigs {
        if (uploadKeystore != null) {
            create("upload") {
                storeFile = uploadKeystore
                storePassword = System.getenv("OM_UPLOAD_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("OM_UPLOAD_KEY_ALIAS") ?: "upload"
                keyPassword = System.getenv("OM_UPLOAD_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (uploadKeystore != null) "upload" else "debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    buildFeatures {
        compose = true
        // app_name and app_title are resValues from brand.properties (above).
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        // Target 17 rather than requesting a JDK 17 toolchain, so the build
        // works on whatever modern JDK is installed.
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }

    // See androidApp/build.gradle.kts: the Android-only contract, once.
    sourceSets["main"].java.srcDirs("src/main/kotlin", "../androidCommon/src/main/kotlin")
}

dependencies {
    implementation(project(":shared"))
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.material.icons.extended)
    implementation(libs.wear.compose.material3)
    implementation(libs.wear.compose.foundation)
    implementation(libs.play.services.wearable)
    implementation(libs.kotlinx.coroutines.play.services)
    // The watch face's surfaces: a Tile next to the face, and a complication on it.
    implementation(libs.wear.tiles)
    implementation(libs.wear.protolayout)
    implementation(libs.wear.protolayout.expression)
    implementation(libs.wear.complications.datasource.ktx)
    implementation(libs.androidx.concurrent.futures.ktx)
}
