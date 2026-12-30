#!/usr/bin/env bash
set -euo pipefail

GRADLE="android/app/build.gradle.kts"
test -f "$GRADLE"

# SQLCipher's supported Android binding requires API 23+.
sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 23/' "$GRADLE"

cat >> "$GRADLE" <<'GRADLE'

// Phase 2 disposable proof-of-concept dependencies; not used by production Store.
dependencies {
    // Mirror the host app's native dependencies so MainActivity and workers compile in this disposable project.
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
    implementation("net.zetetic:sqlcipher-android:4.22.0@aar")
    implementation("androidx.sqlite:sqlite:2.7.0")
    implementation("androidx.work:work-runtime-ktx:2.10.1")
    // Flutter integration_test pins androidx.test:runner 1.3.0 in debugRuntimeClasspath.
    // Keep instrumentation dependencies aligned across variants to avoid Gradle consistent-resolution conflicts.
    androidTestImplementation("androidx.test:runner:1.3.0")
    androidTestImplementation("androidx.test.ext:junit:1.1.3")
}

configurations.all {
    resolutionStrategy {
        force("org.bouncycastle:bcprov-jdk15to18:1.87")
        force("org.bouncycastle:bcpkix-jdk15to18:1.87")
        force("org.bouncycastle:bcutil-jdk15to18:1.87")
    }
}

android {
    defaultConfig {
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    buildTypes {
        getByName("debug") {
            // Install the disposable POC beside the user's normal app; never share its data directory.
            applicationIdSuffix = ".poc"
        }
    }
}
GRADLE
