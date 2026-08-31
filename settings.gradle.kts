pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "open-multisport"

// ---------------------------------------------------------------------------
// Android SDK auto-detection.
//
// The shared Kotlin core, its tests and the Apple side of the project do not
// need the Android SDK. So that `./gradlew :shared:jvmTest` works on a plain
// JDK box (and in Linux CI), the Android modules and the Android target of the
// shared module are only wired in when an SDK is actually present. Override
// explicitly with -Pom.enableAndroid=true|false.
// ---------------------------------------------------------------------------
val androidSdkDir: String? = sequenceOf(
    System.getenv("ANDROID_HOME"),
    System.getenv("ANDROID_SDK_ROOT"),
    runCatching {
        val props = java.io.File(settingsDir, "local.properties")
        if (props.exists()) {
            java.util.Properties().apply { props.inputStream().use { load(it) } }.getProperty("sdk.dir")
        } else null
    }.getOrNull(),
).filterNotNull().firstOrNull { it.isNotBlank() && java.io.File(it).isDirectory }

val explicitToggle: String? = startParameter.projectProperties["om.enableAndroid"]
val enableAndroid: Boolean = explicitToggle?.toBoolean() ?: (androidSdkDir != null)

if (explicitToggle == null) {
    startParameter.projectProperties =
        HashMap(startParameter.projectProperties).apply { put("om.enableAndroid", enableAndroid.toString()) }
}

include(":shared")

if (enableAndroid) {
    include(":androidApp")
    include(":wearApp")
} else {
    logger.lifecycle(
        "open-multisport: no Android SDK found -> Android/Wear OS modules skipped. " +
            "Set ANDROID_HOME (or sdk.dir in local.properties), or pass -Pom.enableAndroid=true.",
    )
}
