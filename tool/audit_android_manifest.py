#!/usr/bin/env python3
"""Fail-closed audit of the merged release APK manifest."""

from pathlib import Path
import re
import sys

permissions_file = Path(sys.argv[1] if len(sys.argv) > 1 else "apk-permissions.txt")
manifest_file = Path(sys.argv[2] if len(sys.argv) > 2 else "merged-manifest.txt")

permissions_text = permissions_file.read_text()
manifest_text = manifest_file.read_text()

actual = set(re.findall(r"uses-permission: name='([^']+)'", permissions_text))
allowed = {
    "android.permission.READ_SMS",
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.CAMERA",
    "android.permission.WAKE_LOCK",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.RECEIVE_BOOT_COMPLETED",
    "android.permission.FOREGROUND_SERVICE",
    # Required by ML Kit GenAI Prompt to bind to Android AICore for Gemini Nano.
    "com.google.android.apps.aicore.service.BIND_SERVICE",
    "com.thisara.finance_app.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
    "com.thisara.finance_app.qa.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
}
required = {
    "android.permission.READ_SMS",
    "android.permission.POST_NOTIFICATIONS",
    "com.google.android.apps.aicore.service.BIND_SERVICE",
}

unexpected = sorted(actual - allowed)
missing = sorted(required - actual)
if unexpected:
    raise SystemExit("Unexpected merged APK permissions: " + ", ".join(unexpected))
if missing:
    raise SystemExit("Required app permissions are missing: " + ", ".join(missing))

if "android.permission.INTERNET" in actual:
    raise SystemExit("The finance app must not request INTERNET permission.")

if not re.search(r"android:allowBackup\([^)]*\)=\(type 0x12\)0x0", manifest_text):
    raise SystemExit("Merged manifest must explicitly set android:allowBackup=false.")

for attribute in (
    r"android:debuggable\([^)]*\)=true",
    r"android:usesCleartextTraffic\([^)]*\)=true",
    r"android:requestLegacyExternalStorage\([^)]*\)=true",
):
    if re.search(attribute, manifest_text):
        raise SystemExit("Unsafe merged manifest attribute detected: " + attribute)

print("Merged APK manifest audit passed.")
print("Allowed permissions: " + ", ".join(sorted(actual)))
print("INTERNET permission: absent")
print("AICore service binding: present (required by ML Kit GenAI Prompt)")
print("android:allowBackup: false")
print("Debuggable/cleartext/legacy external storage: not enabled")
