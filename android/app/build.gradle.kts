plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.glassweb.app"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.glassweb.app"
        minSdk = 26
        // Defaults to 35. Build with -PglasswebTargetSdk=28 if you need to execute
        // rootfs binaries on Android 10+ devices where SELinux blocks exec from app data
        // (see docs/runtime-compat.md).
        targetSdk = (project.findProperty("glasswebTargetSdk") as String?)?.toIntOrNull() ?: 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    packaging {
        jniLibs {
            // extractNativeLibs=true: Android 10+ only allows executing code from the
            // extracted native library dir, where nginx / php-fpm / mariadbd / busybox
            // (shipped as lib*.so in src/main/jniLibs) are launched from.
            useLegacyPackaging = true
            // Keep native libraries untouched; the NDK is not required for this project.
            keepDebugSymbols += "**/*.so"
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
    testImplementation("junit:junit:4.13.2")
    // Real org.json implementation for JVM unit tests (the android.jar stub throws).
    testImplementation("org.json:json:20240303")
}
