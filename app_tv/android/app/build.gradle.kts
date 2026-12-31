import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// La firma sta fuori dal repository: la crea strumenti/firma.ps1.
val cartellaFirma = File(System.getProperty("user.home"), ".studio-tv")
val firma = Properties().apply {
    val f = File(cartellaFirma, "firma.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "it.studio.tv"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "it.studio.tv"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("studio") {
            storeFile = File(cartellaFirma, "firma.jks")
            storePassword = firma.getProperty("password")
            keyAlias = "studio"
            keyPassword = firma.getProperty("password")
        }
    }

    // Il client della VPN è un programma, non una libreria: Android lo avvia solo
    // se all'installazione lo copia fuori dall'apk.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            keepDebugSymbols += "**/libstudio_vpn.so"
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("studio")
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

val media3 = "1.8.0"

dependencies {
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-exoplayer-dash:$media3")
    implementation("androidx.media3:media3-ui:$media3")
}
