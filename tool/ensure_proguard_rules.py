from pathlib import Path
import sys


def matching_brace(text: str, opening: int) -> int:
    depth = 0
    for index in range(opening, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return index
    raise SystemExit("Unbalanced braces in generated Android Gradle file")


candidates = [
    Path("android/app/build.gradle.kts"),
    Path("android/app/build.gradle"),
]
gradle_file = next((path for path in candidates if path.is_file()), None)
if gradle_file is None:
    raise SystemExit("Generated Android app Gradle file was not found")

content = gradle_file.read_text()
build_types = content.find("buildTypes")
if build_types < 0:
    raise SystemExit("Generated Gradle file has no buildTypes block")

release = content.find("release", build_types)
if release < 0:
    raise SystemExit("Generated Gradle file has no release build type")
opening = content.find("{", release)
if opening < 0:
    raise SystemExit("Release build type has no opening brace")
closing = matching_brace(content, opening)
release_block = content[opening + 1:closing]

if "proguard-rules.pro" not in release_block:
    if gradle_file.suffix == ".kts":
        rule = '\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")'
    else:
        rule = "\n            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'"
    content = content[:opening + 1] + rule + content[opening + 1:]

gradle_file.write_text(content)
updated = gradle_file.read_text()
start = updated.find("release", updated.find("buildTypes"))
open_index = updated.find("{", start)
end_index = matching_brace(updated, open_index)
if "proguard-rules.pro" not in updated[open_index:end_index]:
    raise SystemExit("Release build does not reference proguard-rules.pro")

print(f"Configured release shrinker rules in {gradle_file}")

rules_file = Path("android/app/proguard-rules.pro")
if not rules_file.is_file():
    raise SystemExit("Release ProGuard rules file was not generated")
rules = rules_file.read_text()
required_rules = [
    "-keep class net.sqlcipher.** { *; }",
    "-keep class com.tom_roush.** { *; }",
    "-keep class org.bouncycastle.** { *; }",
    "-dontwarn org.bouncycastle.**",
    "-keep class androidx.work.** { *; }",
    "-keep class androidx.startup.** { *; }",
    "-keep class * extends androidx.room.RoomDatabase { *; }",
]
missing_rules = [rule for rule in required_rules if rule not in rules]
if missing_rules:
    raise SystemExit(
        "Release ProGuard rules are missing required SQLCipher/WorkManager/Room "
        "preservation rules: " + ", ".join(missing_rules)
    )
