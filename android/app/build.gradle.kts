import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Push notifications (FCM) only when the Firebase config has been put here by hand (git ignores it; no build fetches it),
// as the Expo app only set `googleServicesFile` when google-services.json existed. Without it the app starts
// Firebase-less: push registration is skipped, local notifications and their channels still work (lib/core/push/).
// One file per build type: src/release/ and src/profile/ (cloud.printbot.app) and src/debug/ (cloud.printbot.app.flutter),
// or a single app-level file with clients for both IDs. A build type without one stops at "google-services.json is missing".
val googleServicesFiles = listOf("google-services.json", "src/release/google-services.json", "src/debug/google-services.json")
if (googleServicesFiles.any { file(it).exists() }) {
    apply(plugin = "com.google.gms.google-services")
}

// Release signing key, kept outside the repository: PRINTBOT_SIGNING_PROPERTIES points at its key.properties
// (storeFile, storePassword, keyAlias, keyPassword), or android/key.properties (git-ignored). Without one, release
// builds are signed with the debug key so `flutter run --release` still works, and Gradle says so: never publish those.
val signingProperties = Properties().apply {
    val path = System.getenv("PRINTBOT_SIGNING_PROPERTIES") ?: rootProject.file("key.properties").path
    val propertiesFile = file(path)
    if (propertiesFile.exists()) FileInputStream(propertiesFile).use { load(it) }
}
val hasReleaseKey = listOf("storeFile", "storePassword", "keyAlias", "keyPassword").all { !signingProperties.getProperty(it).isNullOrBlank() }

// PRINTBOT_STORE=play for a Google Play bundle: without the in-app updater, which Play doesn't allow (src/direct).
val forPlay = System.getenv("PRINTBOT_STORE") == "play"

android {
    namespace = "cloud.printbot.app"
    // 37: receive_sharing_intent compiles against it (only the APIs the build sees; targetSdk is unchanged).
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs core library desugaring (its README).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Same ID as the Expo app, so the Flutter build can replace it in the stores. Debug builds add ".flutter" (below)
        // and install next to the Expo app while the port is under way.
        applicationId = "cloud.printbot.app"
        manifestPlaceholders["appLabel"] = "PrintBot"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (!forPlay) sourceSets.getByName("release").manifest.srcFile("src/direct/AndroidManifest.xml")

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(signingProperties.getProperty("storeFile"))
                storePassword = signingProperties.getProperty("storePassword")
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".flutter"
            manifestPlaceholders["appLabel"] = "PrintBot (Flutter)"
        }
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                logger.warn("PrintBot: no release key (PRINTBOT_SIGNING_PROPERTIES / android/key.properties): signing release with the DEBUG key. Don't publish this build.")
                signingConfigs.getByName("debug")
            }
        }
    }
}

// A release signed with the debug key could be published by mistake: anyone has that key.
gradle.taskGraph.whenReady {
    val releasing = allTasks.any { it.project == project && Regex("(assemble|bundle|package).*Release.*").matches(it.name) }
    if (releasing && !hasReleaseKey && System.getenv("PRINTBOT_DEBUG_SIGNED_RELEASE") != "1") {
        throw GradleException("PrintBot: no release key (PRINTBOT_SIGNING_PROPERTIES / android/key.properties). To try a release build on your own phone: PRINTBOT_DEBUG_SIGNED_RELEASE=1")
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
    // AppCompat launch themes: local_auth's prompt can crash on Android 8 and older without one.
    implementation("androidx.appcompat:appcompat:1.7.0")
    // The version flutter_local_notifications 23's README asks for.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
