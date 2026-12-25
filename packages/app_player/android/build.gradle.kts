// SPDX-License-Identifier: AGPL-3.0-or-later
group = "app.player"
version = "1.0"

plugins { id("com.android.library") }

rootProject.allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

android {
    namespace = "app.player"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

// Apache-2.0, of 2026-09-11.
dependencies { implementation("androidx.media3:media3-exoplayer:1.11.1") }
