"""Starts the app on an emulator and opens its screens. Fails on a crash."""
import re
import subprocess
import sys
import time

PKG = 'com.thisara.finance_app'


def adb(*args, check=True):
    return subprocess.run(['adb', *args], check=check, capture_output=True, text=True).stdout


def fail(why):
    log = adb('logcat', '-d', check=False).splitlines()
    shown = [l for l in log if 'AndroidRuntime' in l or 'flutter' in l]
    print('\n'.join(shown[-80:]))
    sys.exit('SMOKE TEST FAILED: ' + why)


def alive(step, wait=6):
    time.sleep(wait)
    if 'FATAL EXCEPTION' in adb('logcat', '-d'):
        fail(step + ': crashed')
    if not adb('shell', 'pidof', PKG, check=False).strip():
        fail(step + ': not running')


def screen():
    adb('shell', 'uiautomator', 'dump', '/sdcard/ui.xml', check=False)
    return adb('shell', 'cat', '/sdcard/ui.xml', check=False)


def find(label):
    """Centre of the first item whose text starts with [label]."""
    for node in re.findall(r'<node [^>]*>', screen()):
        texts = re.findall(r'(?:text|content-desc)="([^"]*)"', node)
        if any(t.startswith(label) for t in texts):
            x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node).groups())
            return (x1 + x2) // 2, (y1 + y2) // 2
    return None


def see(label, step):
    for _ in range(8):
        at = find(label)
        if at:
            print('ok:', step)
            return at
        time.sleep(2)
    print(screen()[:4000])
    fail(f'{step}: "{label}" is not on the screen')


def tap(label, step):
    x, y = see(label, step)
    adb('shell', 'input', 'tap', str(x), str(y))
    alive(step, 3)


def start(step):
    adb('shell', 'am', 'force-stop', PKG)
    adb('logcat', '-c')
    adb('shell', 'am', 'start', '-W', '-n', PKG + '/.MainActivity')
    alive(step, 10)
    see('MONTH OVERVIEW', step)


def main():
    apk, older = sys.argv[1], sys.argv[2:]
    for old in older:
        adb('uninstall', PKG, check=False)
        adb('install', old)
        start('old version ' + old)
        adb('install', '-r', apk)
        start('update over ' + old)
    adb('uninstall', PKG, check=False)
    adb('install', apk)
    start('fresh install')
    adb('shell', 'pm', 'grant', PKG, 'android.permission.READ_SMS')
    start('second start')
    tap('Activity', 'Activity tab')
    see('Transactions', 'Activity screen')
    tap('Reports', 'Reports tab')
    see('THIS MONTH', 'Reports screen')
    tap('More', 'More tab')
    tap('Credit cards', 'accounts')
    see('No financial accounts', 'accounts screen')
    adb('shell', 'input', 'keyevent', '4')
    tap('Bank statements', 'statements')
    see('Choose statement PDF', 'statement screen')
    adb('shell', 'input', 'keyevent', '4')
    tap('Messages', 'Messages tab')
    tap('Open SMS import', 'SMS import')
    tap('Read SMS', 'reading SMS')
    tap('Weekly background scan', 'turning the weekly scan on')
    tap('Test background scan now', 'running the background scan')
    alive('after the background scan', 15)
    start('restart with the weekly scan on')
    print('SMOKE TEST PASSED')


main()
