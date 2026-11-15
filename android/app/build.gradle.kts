
plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.example.y_pree_beta_3"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "26.1.10909125"

    defaultConfig {
        applicationId = "com.example.y_pree_beta_3"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildTypes {
        getByName("release") {
            // Existing signing configuration
            signingConfig = signingConfigs.getByName("debug")

            // Enable R8 optimizations
            isMinifyEnabled = true
            isShrinkResources = true

            // Apply ProGuard rules
            proguardFiles(
                getDefaultProguardFile(
                    "proguard-android-optimize.txt"
                ),
                "proguard-rules.pro"
            )
        }
    }
}

dependencies {
    implementation(
        platform("com.google.firebase:firebase-bom:34.7.0")
    )

    implementation("com.google.firebase:firebase-analytics")
    implementation("com.google.firebase:firebase-appcheck-debug")

    coreLibraryDesugaring(
        "com.android.tools:desugar_jdk_libs:2.1.4"
    )
}

flutter {
    source = "../.."
}
