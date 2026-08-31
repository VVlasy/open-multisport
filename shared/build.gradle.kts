import org.jetbrains.kotlin.gradle.ExperimentalKotlinGradlePluginApi
import org.jetbrains.kotlin.gradle.plugin.mpp.apple.XCFramework

plugins {
    alias(libs.plugins.kotlinMultiplatform)
    alias(libs.plugins.kotlinSerialization)
}

// See settings.gradle.kts - the Android target is only wired in when an SDK is present.
val enableAndroid: Boolean = (findProperty("om.enableAndroid") as String?)?.toBoolean() ?: true

if (enableAndroid) {
    apply(plugin = "com.android.library")
}

kotlin {
    jvm()

    if (enableAndroid) {
        @OptIn(ExperimentalKotlinGradlePluginApi::class)
        androidTarget {
            compilations.all {
                compileTaskProvider.configure {
                    compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
                }
            }
        }
    }

    // One XCFramework carries both the iOS and the watchOS slices, so the phone
    // app and the watch app link the exact same core.
    val xcf = XCFramework("Shared")
    listOf(
        iosArm64(),
        iosSimulatorArm64(),
        watchosArm64(),           // Apple Watch device (arm64_32)
        watchosSimulatorArm64(),  // watchOS simulator on Apple silicon
        watchosDeviceArm64(),     // newer arm64 watch devices
    ).forEach { target ->
        target.binaries.framework {
            baseName = "Shared"
            // Static: nothing to embed or re-sign, which keeps the watch app simple.
            isStatic = true
            xcf.add(this)
            export(libs.kotlinx.coroutines.core)
        }
    }

    sourceSets {
        commonMain.dependencies {
            api(libs.kotlinx.coroutines.core)
            implementation(libs.kotlinx.serialization.json)
            implementation(libs.ktor.client.core)
            implementation(libs.ktor.client.content.negotiation)
            implementation(libs.ktor.client.logging)
            implementation(libs.ktor.serialization.kotlinx.json)
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.kotlinx.coroutines.test)
            implementation(libs.ktor.client.mock)
        }
        appleMain.dependencies {
            implementation(libs.ktor.client.darwin)
        }
        jvmMain.dependencies {
            implementation(libs.ktor.client.okhttp)
        }
        if (enableAndroid) {
            androidMain.dependencies {
                implementation(libs.ktor.client.okhttp)
                // Barcode rendering lives here so the phone and the watch app
                // draw codes from exactly the same code path.
                implementation(libs.zxing.core)
            }
        }
    }
}

if (enableAndroid) {
    extensions.configure(com.android.build.api.dsl.LibraryExtension::class.java) {
        namespace = "app.openmultisport.core"
        compileSdk = libs.versions.androidCompileSdk.get().toInt()
        defaultConfig {
            minSdk = libs.versions.androidMinSdk.get().toInt()
        }
        compileOptions {
            sourceCompatibility = JavaVersion.VERSION_17
            targetCompatibility = JavaVersion.VERSION_17
        }
    }
}

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
    compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
}

tasks.withType<Test>().configureEach {
    testLogging {
        events("passed", "skipped", "failed")
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}
