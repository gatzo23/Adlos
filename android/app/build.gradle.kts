import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.kaitech.adlos"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kaitech.adlos"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            val propStoreFile = keystoreProperties.getProperty("storeFile")
                ?: System.getenv("ADLOS_KEYSTORE_FILE")
            val propStorePassword = keystoreProperties.getProperty("storePassword")
                ?: System.getenv("ADLOS_KEYSTORE_PASSWORD")
            val propKeyAlias = keystoreProperties.getProperty("keyAlias")
                ?: System.getenv("ADLOS_KEY_ALIAS")
            val propKeyPassword = keystoreProperties.getProperty("keyPassword")
                ?: System.getenv("ADLOS_KEY_PASSWORD")

            val keystoreFile = if (!propStoreFile.isNullOrBlank()) file(propStoreFile) else null
            if (keystoreFile != null && keystoreFile.exists() &&
                !propStorePassword.isNullOrBlank() &&
                !propKeyAlias.isNullOrBlank() &&
                !propKeyPassword.isNullOrBlank()
            ) {
                storeFile = keystoreFile
                storePassword = propStorePassword
                keyAlias = propKeyAlias
                keyPassword = propKeyPassword
            } else {
                val debugSigning = signingConfigs.getByName("debug")
                storeFile = debugSigning.storeFile
                storePassword = debugSigning.storePassword
                keyAlias = debugSigning.keyAlias
                keyPassword = debugSigning.keyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
        
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
    implementation("com.google.android.gms:play-services-mlkit-document-scanner:16.0.0-beta1")
}
