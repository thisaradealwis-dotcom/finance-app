#!/usr/bin/env python3
"""Fail CI if the disabled SMS worker regains a path to persistent storage."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
worker = (ROOT / "android/app/src/main/kotlin/com/thisara/finance_app/WeeklySmsWorker.kt").read_text()
activity = (ROOT / "android/app/src/main/kotlin/com/thisara/finance_app/MainActivity.kt").read_text()
screen = (ROOT / "lib/screens/sms_screen.dart").read_text()

forbidden_worker_patterns = (
    r"android\\.database\\.sqlite",
    r"SQLiteDatabase",
    r"Telephony\\.Sms",
    r"READ_SMS",
    r"getDatabasePath",
    r"finance\\.db",
    r"FileOutputStream",
    r"openFileOutput",
    r"writeBytes",
    r"DatabaseKeyManager",
)
for pattern in forbidden_worker_patterns:
    if re.search(pattern, worker):
        sys.exit(f"SMS worker security boundary violation: {pattern}")

if "override fun doWork(): Result = Result.success()" not in worker:
    sys.exit("SMS worker must remain a no-op until encrypted staging is approved.")

for pattern in (
    r"OneTimeWorkRequestBuilder<WeeklySmsWorker>",
    r"PeriodicWorkRequestBuilder<WeeklySmsWorker>",
    r"enqueueUniquePeriodicWork",
):
    if re.search(pattern, activity):
        sys.exit(f"Background SMS scheduling is not allowed: {pattern}")

if "disableBackgroundSmsScan()" not in activity:
    sys.exit("Legacy background SMS jobs must be cancelled.")
if "cancelUniqueWork(\"finance-weekly-sms-scan\")" not in activity:
    sys.exit("Legacy periodic SMS work must be cancelled.")
if "cancelUniqueWork(\"finance-weekly-sms-manual-test\")" not in activity:
    sys.exit("Legacy manual SMS work must be cancelled.")
if "Weekly background scan unavailable" not in screen:
    sys.exit("The UI must disclose that background SMS scanning is disabled.")
if "Use Read SMS to scan manually" not in screen:
    sys.exit("The UI must direct users to the manual SMS workflow.")

print("SMS worker containment audit passed.")
