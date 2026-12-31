#!/usr/bin/env bash
set -euo pipefail

GRADLE="android/app/build.gradle.kts"
test -f "$GRADLE"

# ML Kit GenAI Prompt requires API 26+; SQLCipher also runs above its API 23 floor.
sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 26/' "$GRADLE"

cat >> "$GRADLE" <<'GRADLE'

// Phase 2 disposable proof-of-concept dependencies; not used by production Store.
dependencies {
    // Mirror the host app's native dependencies so MainActivity and workers compile in this disposable project.
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
    implementation("net.zetetic:sqlcipher-android:4.22.0@aar")
    implementation("androidx.sqlite:sqlite:2.7.0")
    implementation("androidx.work:work-runtime-ktx:2.10.1")
    // Mirror the on-device model runtimes used by the production Android host.
    implementation("com.google.mlkit:genai-prompt:1.0.0")
    implementation("com.google.ai.edge.litertlm:litertlm-android:0.21.0")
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

# The POC build also compiles the production MainActivity and its on-device AI bridge.
grep -q 'com.google.mlkit:genai-prompt:1.0.0' "$GRADLE"
grep -q 'com.google.ai.edge.litertlm:litertlm-android:0.21.0' "$GRADLE"
grep -q 'minSdk = 26' "$GRADLE"
