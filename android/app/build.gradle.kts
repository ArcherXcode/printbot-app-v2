plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Push notifications (FCM) only when the Firebase config has been put in this folder by hand (no build fetches it), as
// the Expo app only sets `googleServicesFile` when google-services.json exists. Without it the app starts Firebase-less:
// push registration is skipped, local notifications and their channels still work (lib/core/push/). The file needs a
// client for the debug ID (cloud.printbot.app.flutter) too, or debug builds stop at "No matching client found".
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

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

    buildTypes {
        debug {
            applicationIdSuffix = ".flutter"
            manifestPlaceholders["appLabel"] = "PrintBot (Flutter)"
        }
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

dependencies {
    // AppCompat launch themes: local_auth's prompt can crash on Android 8 and older without one.
    implementation("androidx.appcompat:appcompat:1.7.0")
    // The version flutter_local_notifications 23's README asks for.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
