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
    """Centre of the item saying [label], or else the first starting with it."""
    nodes = []
    for node in re.findall(r'<node [^>]*>', screen()):
        texts = re.findall(r'(?:text|content-desc)="([^"]*)"', node)
        nodes.append((node, texts))
    hits = [n for n, texts in nodes if label in texts] or [
        n for n, texts in nodes if any(t.startswith(label) for t in texts)]
    if not hits:
        return None
    x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', hits[0]).groups())
    return (x1 + x2) // 2, (y1 + y2) // 2


def see(label, step):
    for attempt in range(8):
        at = find(label)
        if at:
            print('ok:', step)
            return at
        if attempt >= 2:
            # It may be further down the list.
            adb('shell', 'input', 'swipe', '500', '1600', '500', '900', '300')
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


def type_in(text):
    time.sleep(2)
    adb('shell', 'input', 'text', text)
    adb('shell', 'input', 'keyevent', '66')
    alive('typing', 4)


def import_statement():
    """Opens a locked, made-up statement and saves it."""
    adb('push', 'tool/made-up-statement.pdf', '/sdcard/Download/made-up-statement.pdf')
    tap('Bank statements', 'statements')
    tap('Choose statement PDF', 'choosing a file')
    if not find('made-up-statement'):
        tap('Show roots', 'file places')
        tap('Downloads', 'Downloads folder')
    tap('made-up-statement', 'picking the statement')
    see('Statement password', 'password question')
    type_in('test123')
    see('Check before saving', 'preview before saving')
    tap('Save', 'saving the statement')
    see('Sampath card: totals checked', 'statement saved')
    adb('shell', 'input', 'keyevent', '4')


def backup_file():
    """Saves a backup through the system file chooser and reads it back."""
    tap('Home', 'Home tab')
    tap('Backup and export', 'backup menu')
    tap('Save backup to a file', 'save backup')
    if find('SAVE'):
        tap('SAVE', 'choosing where to save')
    else:
        tap('Save', 'choosing where to save')
    saved = adb('shell', 'ls', '/sdcard/Download')
    if 'finance-backup-' not in saved:
        fail('backup file was not written: ' + saved)
    print('ok: backup file written')
    tap('Backup and export', 'backup menu again')
    tap('Restore from a file', 'restore')
    if not find('finance-backup-'):
        tap('Show roots', 'file places')
        tap('Downloads', 'Downloads folder')
    tap('finance-backup-', 'picking the backup')
    see('Restore this backup?', 'backup is readable')
    tap('Restore', 'restoring')
    if find('Restore this backup?'):
        fail('the restore question did not close')
    see('MONTH OVERVIEW', 'back on Home after restoring')


def reminder():
    """A scheduled reminder must really reach the notification bar."""
    adb('shell', 'pm', 'grant', PKG, 'android.permission.POST_NOTIFICATIONS')
    tap('Home', 'Home tab for bills')
    tap('Bills and due dates', 'bills screen')
    tap('Test reminder', 'test reminder')
    for _ in range(12):
        time.sleep(5)
        if 'Test reminder' in adb('shell', 'dumpsys', 'notification', '--noredact'):
            print('ok: reminder shown')
            adb('shell', 'input', 'keyevent', '4')
            return
    fail('the test reminder never appeared')


def app_lock():
    """Turns the lock on, restarts, and unlocks with the phone's PIN."""
    adb('shell', 'locksettings', 'set-pin', '1234')
    start_app()
    see('MONTH OVERVIEW', 'start with a PIN set')
    tap('More', 'More tab')
    tap('Settings', 'settings')
    tap('App lock', 'asking to turn the lock on')
    type_in('1234')
    see('App lock', 'lock turned on')
    start_app()
    time.sleep(4)
    if 'MONTH OVERVIEW' in screen():
        fail('records visible while locked')
    type_in('1234')
    see('MONTH OVERVIEW', 'unlocked')
    adb('shell', 'locksettings', 'clear', '--old', '1234')


def start_app():
    adb('shell', 'am', 'force-stop', PKG)
    adb('logcat', '-c')
    adb('shell', 'am', 'start', '-W', '-n', PKG + '/.MainActivity')
    alive('start', 8)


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
    import_statement()
    backup_file()
    reminder()
    tap('Messages', 'Messages tab')
    tap('Open SMS import', 'SMS import')
    tap('Read SMS', 'reading SMS')
    tap('Weekly background scan', 'turning the weekly scan on')
    tap('Test background scan now', 'running the background scan')
    alive('after the background scan', 15)
    start('restart with the weekly scan on')
    app_lock()
    print('SMOKE TEST PASSED')


main()
