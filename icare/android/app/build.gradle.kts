plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // START: FlutterFire Configuration
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val turtleSoftware = file(System.getenv("TURTLE_SOFTWARE_DIR") ?: "../../../../turtle_software")
val nativeAbis = (project.findProperty("target-platform") as? String ?: "android-arm64,android-x64")
    .split(",").mapNotNull { when (it) { "android-arm64" -> "arm64-v8a"; "android-x64" -> "x86_64"; else -> null } }
require(nativeAbis.isNotEmpty()) { "Native Datafriend requires android-arm64 or android-x64" }

android {
    namespace = "com.example.cljd_icare"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.cljd_icare"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    externalNativeBuild {
        cmake { path = file("$turtleSoftware/datafriend/CMakeLists.txt") }
    }
    sourceSets.getByName("main").java.srcDir("$turtleSoftware/datafriend")

    buildTypes {
        configureEach {
            ndk.abiFilters.clear()
            ndk.abiFilters.addAll(nativeAbis)
        }
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "$turtleSoftware/datafriend/proguard-rules.pro")
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
