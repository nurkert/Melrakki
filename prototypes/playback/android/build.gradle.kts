// SPDX-License-Identifier: AGPL-3.0-or-later
group = "prototype.playback"
version = "1.0"

plugins { id("com.android.library") }

rootProject.allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

android {
    namespace = "prototype.playback"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies { implementation("androidx.media3:media3-exoplayer:1.11.1") }
