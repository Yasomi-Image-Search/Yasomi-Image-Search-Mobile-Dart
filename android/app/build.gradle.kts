plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "org.yasomi.yasomi_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "org.yasomi.yasomi_mobile"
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
        release {
            // Release artifacts are unsigned; signing is configured only by the centralized Installer release process.
        }
    }
}

// Match every packaged JNI dependency to the requested Flutter targets. Flutter's
// default ABI filter includes all supported ABIs even for a single-target build.
androidComponents {
    finalizeDsl { configuration ->
        if (project.findProperty("split-per-abi")?.toString() != "true") {
            val targets = project.findProperty("target-platform")?.toString()
            if (targets != null) {
                val abiNames = mapOf("android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a", "android-x64" to "x86_64")
                val requested = targets.split(",").map { abiNames[it] ?: error("Unsupported Android target: $it") }
                configuration.defaultConfig.ndk.abiFilters.clear()
                configuration.defaultConfig.ndk.abiFilters.addAll(requested)
            }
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

// Latest stable Core compatible with this pinned API36 toolchain; 1.18+ requires36.1.
dependencies { implementation("androidx.core:core:1.17.0") }
// Scoped release inventory; central packaging validates all applicable license bodies.
apply(from = rootProject.file("runtime-compliance.gradle"))
