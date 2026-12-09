plugins {
    id("com.android.application")
}

android {
    namespace = "com.yeahhha31.snap_mobile.wear"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.yeahhha31.snap_mobile"
        minSdk = 30
        targetSdk = 36
        versionCode = 2
        versionName = "0.1.1"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation("com.google.android.gms:play-services-wearable:20.0.1")
}
