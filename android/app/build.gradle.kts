import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.recitequran.app"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    val keystoreProperties = Properties()
    val keystorePropertiesFile = rootProject.file("key.properties")
    val hasKeyProperties = keystorePropertiesFile.exists()

    if (hasKeyProperties) {
        keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.recitequran.hw_ai"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (hasKeyProperties) {
                val storePass = keystoreProperties.getProperty("storePassword")
                val keyPass = keystoreProperties.getProperty("keyPassword")
                val alias = keystoreProperties.getProperty("keyAlias")
                val storePath = keystoreProperties.getProperty("storeFile")

                if (storePass != null && keyPass != null && alias != null && storePath != null) {
                    keyAlias = alias
                    keyPassword = keyPass
                    storeFile = file(storePath)
                    storePassword = storePass
                }
            }
        }
    }

    buildTypes {
        getByName("release") {
            if (hasKeyProperties &&
                keystoreProperties.containsKey("storePassword") &&
                keystoreProperties.containsKey("keyPassword") &&
                keystoreProperties.containsKey("keyAlias") &&
                keystoreProperties.containsKey("storeFile")) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                println("key.properties missing. Signing release with debug keystore for easy installation.")
                signingConfig = signingConfigs.getByName("debug")
            }

            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    packaging {
        jniLibs {
            pickFirsts.add("**/libonnxruntime.so")
            pickFirsts.add("**/libc++_shared.so")
            useLegacyPackaging = true
        }
    }

    androidResources {
        noCompress += listOf("onnx", "npy")
    }
}

// AGP 9.0: kotlinOptions est supprimé, utiliser compilerOptions
kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation(fileTree(mapOf("dir" to "libs", "include" to listOf("*.jar"))))
    implementation("androidx.appcompat:appcompat:1.6.1")
    implementation("androidx.viewpager:viewpager:1.0.0")
    implementation("com.google.android.play:asset-delivery:2.2.2")
    implementation("com.google.android.play:asset-delivery-ktx:2.2.2")
}