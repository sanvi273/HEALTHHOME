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
            jniLibs.srcDirs("src/main/jniLibs")
        }
    }

    defaultConfig {
        applicationId = "com.healthhome.in"

        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion

        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // ==================================================
        // NATIVE C++ ABI
        // ==================================================
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    // ======================================================
    // CMAKE / NATIVE C++ BUILD
    // ======================================================

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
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

