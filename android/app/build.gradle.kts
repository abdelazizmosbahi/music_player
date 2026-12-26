plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.localwave.localwave"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.localwave.player"
        manifestPlaceholders["appLabel"] = "LocalWave Player"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // jaudiotagger (lyrics tag writing) needs java.nio.file → API 26+
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // On GitHub Actions the key comes from the LOCALWAVE_KEYSTORE secret (decoded
    // to a file by the workflow). It is the same key as this PC's, so APKs built
    // there install as UPDATES over the app on the phone (no data loss).
    val ciKeystore = System.getenv("LOCALWAVE_KEYSTORE_FILE")
    signingConfigs {
        if (ciKeystore != null && file(ciKeystore).exists()) {
            create("ci") {
                storeFile = file(ciKeystore)
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
    }

    // The optional "lint vital" check crashed on CI inside a plugin; it doesn't
    // change the app, so skip it for release builds (also faster).
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    buildTypes {
        // Debug builds install next to the real app ("LocalWave Debug"),
        // so testing never replaces it or touches its data.
        debug {
            applicationIdSuffix = ".debug"
            manifestPlaceholders["appLabel"] = "LocalWave Player Debug"
        }
        release {
            signingConfig = signingConfigs.findByName("ci") ?: signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
    // Reads/writes lyrics inside MP3 (ID3 USLT), FLAC/OGG (LYRICS), M4A (©lyr) files
    implementation("net.jthink:jaudiotagger:3.0.1")
}
