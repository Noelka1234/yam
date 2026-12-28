plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.noelka.yam"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.noelka.yam"
        manifestPlaceholders["yamLabel"] = "Yam"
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

    signingConfigs {
        System.getenv("YAM_KEYSTORE")?.let { path ->
            create("distribution") {
                storeFile = file(path)
                storePassword = System.getenv("YAM_STORE_PASSWORD")
                keyAlias = System.getenv("YAM_KEY_ALIAS")
                keyPassword = System.getenv("YAM_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        debug {
            // Optional isolated preview app, installable alongside an existing build.
            if (System.getenv("YAM_TEST_INSTALL") == "1") {
                applicationIdSuffix = ".preview"
                manifestPlaceholders["yamLabel"] = "Yam Preview"
            }
        }
        release {
            if (System.getenv("YAM_TEST_INSTALL") == "1") {
                applicationIdSuffix = ".preview"
                manifestPlaceholders["yamLabel"] = "Yam Preview"
            }
            // Local and CI builds are for testing. A release must have its own key.
            if (System.getenv("YAM_KEYSTORE") != null) {
                signingConfig = signingConfigs.getByName("distribution")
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
