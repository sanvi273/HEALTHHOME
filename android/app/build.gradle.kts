import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.example.healthhome"

    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }

    defaultConfig {
        applicationId = "com.healthhome.in"

        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion

        versionCode = flutter.versionCode
        versionName = flutter.versionName

    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { rootProject.file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    // ======================================================
    // BUILD TYPES
    // ======================================================

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            // Smaller, faster release app: remove unused code and resources.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    // ======================================================
    // SMALLER APP
    // ======================================================
    packaging {
        jniLibs {
            // Compress native libraries inside the APK so the APK file is
            // about 30 MB. (Android unpacks them on install, so the installed
            // size shown in phone settings is larger than the APK file.)
            useLegacyPackaging = true

            // Agora add-ons HealthHome never uses (beauty filters, virtual
            // background, lip sync, spatial audio, screen sharing, etc.).
            // Video calls keep working with Agora's standard audio processing.
            excludes += listOf(
                "**/libagora_lip_sync_extension.so",
                "**/libagora_clear_vision_extension.so",
                "**/libagora_spatial_audio_extension.so",
                "**/libagora_face_capture_extension.so",
                "**/libagora_segmentation_extension.so",
                "**/libagora_audio_beauty_extension.so",
                "**/libagora_content_inspect_extension.so",
                "**/libagora_video_quality_analyzer_extension.so",
                "**/libagora_video_av1_encoder_extension.so",
                "**/libagora_face_detection_extension.so",
                "**/libagora_screen_capture_extension.so",
                // Removed to save about 5.5 MB (call audio still works, with
                // standard instead of AI noise and echo cancellation).
                "**/libagora_ai_noise_suppression_extension.so",
                "**/libagora_ai_echo_cancellation_extension.so"
            )
        }
    }
}

val verifyReleaseSigningConfig by tasks.registering {
    doLast {
        check(keystorePropertiesFile.isFile) {
            "Missing android/key.properties. Add the Play Console upload keystore settings before building a release."
        }

        val requiredProperties = listOf("storePassword", "keyPassword", "keyAlias", "storeFile")
        val missingProperties = requiredProperties.filter { keystoreProperties.getProperty(it).isNullOrBlank() }
        check(missingProperties.isEmpty()) {
            "Missing release signing properties: ${missingProperties.joinToString(", ")}"
        }

        val keystoreFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
        check(keystoreFile.isFile) {
            "Release keystore not found at ${keystoreFile.absolutePath}"
        }
    }
}

tasks.matching { it.name == "bundleRelease" || it.name == "assembleRelease" }.configureEach {
    dependsOn(verifyReleaseSigningConfig)
}

// ==========================================================
// FLUTTER
// ==========================================================

flutter {
    source = "../.."
}

// ==========================================================
// DEPENDENCIES
// ==========================================================

dependencies {
    coreLibraryDesugaring(
        "com.android.tools:desugar_jdk_libs:2.1.2"
    )
}

