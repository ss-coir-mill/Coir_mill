plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.ssms.accountmanager"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ssms.accountmanager"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 21)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            ndk {
                // Production release APKs target 64-bit ARM64 only (excludes x86_64 & armeabi-v7a)
                abiFilters.clear()
                abiFilters += listOf("arm64-v8a")
            }
        }
    }

    if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }) {
        packaging {
            jniLibs {
                excludes += listOf(
                    "**/armeabi-v7a/**",
                    "**/armeabi/**",
                    "**/x86_64/**",
                    "**/x86/**"
                )
            }
        }
    }
}

flutter {
    source = "../.."
}
