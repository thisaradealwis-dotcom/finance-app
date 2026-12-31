#!/usr/bin/env python3
"""Run the Android emulator preflight and Flutter integration test.

Kept in Python so the emulator action does not split multi-line shell control
blocks into separate commands. The only credential used is the disposable PIN
provisioned on this CI emulator.
"""
from __future__ import annotations

import glob
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ADB = ["adb", "-s", "emulator-5554"]
PACKAGE = "com.thisara.finance_app"


def run(args: list[str], *, timeout: int = 120, check: bool = True,
        capture: bool = False) -> subprocess.CompletedProcess[str]:
    # The emulator action can lose its host ADB server while booting. Retry
    # only that infrastructure failure; do not mask real device/test errors.
    if args and args[0] == "adb":
        result: subprocess.CompletedProcess[str] | None = None
        for attempt in range(4):
            result = subprocess.run(
                args, text=True, timeout=timeout, check=False,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            )
            output = result.stdout or ""
            daemon_lost = (
                "Unable to connect to adb daemon" in output
                or "daemon not running" in output.lower()
            )
            device_offline = (
                "device offline" in output.lower()
                or "no devices/emulators found" in output.lower()
            )
            if result.returncode == 0 or not (daemon_lost or device_offline):
                if not capture and output:
                    print(output, end="")
                if check and result.returncode != 0:
                    raise subprocess.CalledProcessError(
                        result.returncode, args, output=output
                    )
                return result
            if attempt < 3:
                if daemon_lost:
                    subprocess.run(
                        ["adb", "start-server"], text=True, timeout=15, check=False,
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                    )
                else:
                    subprocess.run(
                        ["adb", "reconnect", "offline"], text=True, timeout=15,
                        check=False, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                    )
                try:
                    subprocess.run(
                        ADB + ["wait-for-device"], text=True, timeout=30, check=False,
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                    )
                except subprocess.TimeoutExpired:
                    pass
                time.sleep(2)
        assert result is not None
        if check:
            raise subprocess.CalledProcessError(
                result.returncode, args, output=result.stdout
            )
        return result

    return subprocess.run(
        args, text=True, timeout=timeout, check=check,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.STDOUT if capture else None,
    )


def wait_for_boot() -> None:
    run(["adb", "start-server"], timeout=15)
    run(ADB + ["wait-for-device"], timeout=120)
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline:
        result = run(ADB + ["shell", "getprop", "sys.boot_completed"],
                     timeout=10, check=False, capture=True)
        if result.stdout and result.stdout.strip().endswith("1"):
            return
        time.sleep(2)
    raise RuntimeError("Android emulator did not finish booting")


def authenticate_prompt(stop: threading.Event) -> None:
    deadline = time.monotonic() + 120
    while not stop.is_set() and time.monotonic() < deadline:
        result = run(ADB + ["shell", "dumpsys", "window"],
                     timeout=10, check=False, capture=True)
        window_state = result.stdout or ""
        if re.search(r"ConfirmDeviceCredential|ConfirmLockPassword",
                     window_state, re.IGNORECASE):
            run(ADB + ["shell", "input", "text", "1234"], timeout=10, check=False)
            run(ADB + ["shell", "input", "keyevent", "66"], timeout=10, check=False)
        stop.wait(1)


def main() -> int:
    wait_for_boot()
    run(ADB + ["shell", "locksettings", "set-pin", "1234"])
    run(["adb", "start-server"])
    run(ADB + ["wait-for-device"])
    # Some hosted emulator images deny clearing the main log buffer; this is diagnostic only.
    run(ADB + ["logcat", "-c"], check=False)
    run(ADB + ["install", "-r", "build/app/outputs/flutter-apk/app-release.apk"])
    run(ADB + ["shell", "am", "force-stop", PACKAGE])
    run(ADB + ["shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity"])
    time.sleep(3)
    process = run(ADB + ["shell", "pidof", PACKAGE],
                  timeout=10, check=False, capture=True)
    if process.returncode != 0 or not (process.stdout or "").strip():
        run(ADB + ["logcat", "-d", "-v", "threadtime"], check=False)
        raise RuntimeError("Native app startup preflight failed")
    run(ADB + ["shell", "am", "force-stop", PACKAGE])
    run(ADB + ["uninstall", PACKAGE])

    log_path = Path(tempfile.gettempdir()) / "finance-emulator-logcat.txt"
    with log_path.open("w", encoding="utf-8") as log_file:
        run(["adb", "start-server"])
        run(ADB + ["wait-for-device"])
        logcat = subprocess.Popen(ADB + ["logcat", "-v", "threadtime"],
                                  stdout=log_file, stderr=subprocess.STDOUT,
                                  text=True)
        stop = threading.Event()
        auth = threading.Thread(target=authenticate_prompt, args=(stop,), daemon=True)
        auth.start()
        try:
            test = run(
                ["timeout", "--foreground", "300s", "flutter", "test",
                 "--no-pub", "--verbose",
                 "integration_test",
                 "-d", "emulator-5554"],
                timeout=330, check=False,
            )
        finally:
            stop.set()
            auth.join(timeout=5)
            logcat.terminate()
            try:
                logcat.wait(timeout=5)
            except subprocess.TimeoutExpired:
                logcat.kill()
                logcat.wait(timeout=5)

    if test.returncode != 0:
        print("Android logcat after integration-test failure:")
        try:
            lines = log_path.read_text(encoding="utf-8", errors="replace").splitlines()
            print("\n".join(lines[-1200:]))
        except OSError as error:
            print(f"Could not read logcat: {error}")
        run(ADB + ["shell", "pidof", PACKAGE], check=False)
        run(ADB + ["shell", "dumpsys", "activity", "activities"], check=False)
        return test.returncode

    wait_for_boot()
    apk = "finance-app.apk" if Path("finance-app.apk").exists() else "build/app/outputs/flutter-apk/app-release.apk"
    older = sorted(glob.glob("older-*.apk"))
    return run(["python3", "tool/smoke.py", apk, *older],
               timeout=300, check=False).returncode


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, subprocess.SubprocessError, RuntimeError) as error:
        print(f"Android emulator validation failed: {error}", file=sys.stderr)
        raise SystemExit(1)
