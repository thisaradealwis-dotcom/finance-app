#!/usr/bin/env bash
set -euo pipefail

GRADLE="android/app/build.gradle.kts"
test -f "$GRADLE"

# SQLCipher's supported Android binding requires API 23+.
sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 23/' "$GRADLE"

cat >> "$GRADLE" <<'GRADLE'

// Phase 2 disposable proof-of-concept dependencies; not used by production Store.
dependencies {
    implementation("net.zetetic:sqlcipher-android:4.22.0@aar")
    implementation("androidx.sqlite:sqlite:2.7.0")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
}

android {
    defaultConfig {
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
}
GRADLE
