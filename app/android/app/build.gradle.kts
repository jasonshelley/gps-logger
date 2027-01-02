plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "au.shelley.catch_log"
    compileSdk = 37 // permission_handler needs 37; targetSdk stays at Flutter's default
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "au.shelley.catch_log"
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

    // Release builds from GitHub Actions are signed with the key in the
    // repository's secrets (see docs/releases.md). That key is the one the PC
    // used, so a phone with an older build installs the update over the top
    // and keeps its data. Without CATCHLOG_KEYSTORE, a release build falls back
    // to this machine's debug key, as before.
    val ciKeystore = System.getenv("CATCHLOG_KEYSTORE")
    signingConfigs {
        if (ciKeystore != null) {
            create("ci") {
                storeFile = file(ciKeystore)
                storePassword = System.getenv("CATCHLOG_STORE_PASSWORD") ?: "android"
                keyAlias = System.getenv("CATCHLOG_KEY_ALIAS") ?: "androiddebugkey"
                keyPassword = System.getenv("CATCHLOG_KEY_PASSWORD") ?: "android"
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (ciKeystore != null) "ci" else "debug")
        }
    }
}

// Releases are built for arm64 alone (.github/workflows), but a plugin's ready-made
// libraries come along for every kind of phone. sherpa_onnx's would double the download.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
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
