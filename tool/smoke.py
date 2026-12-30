"""Starts the app on an emulator and opens its screens. Fails on a crash."""
import os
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
    """Centre of an accessible item matching its visible text or input hint."""
    wanted = " ".join(label.casefold().split())
    nodes = []
    for node in re.findall(r'<node [^>]*>', screen()):
        attributes = dict(re.findall(r'([a-zA-Z0-9_-]+)="([^"]*)"', node))
        values = [
            attributes.get("text", ""),
            attributes.get("content-desc", ""),
            attributes.get("hint", ""),
        ]
        normalized = [" ".join(value.casefold().split()) for value in values if value]
        nodes.append((node, normalized))
    hits = [n for n, values in nodes if wanted in values] or [
        n for n, values in nodes if any(wanted in value for value in values)]
    if not hits:
        return None
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', hits[0])
    if not bounds:
        return None
    x1, y1, x2, y2 = map(int, bounds.groups())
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
    print(screen()[:20000])
    fail(f'{step}: "{label}" is not on the screen')


def tap(label, step):
    x, y = see(label, step)
    adb('shell', 'input', 'tap', str(x), str(y))
    alive(step, 3)


def start(step, expect_home=True):
    adb('shell', 'am', 'force-stop', PKG)
    adb('logcat', '-c')
    adb('shell', 'am', 'start', '-W', '-n', PKG + '/.MainActivity')
    alive(step, 10)
    if expect_home:
        see('THIS MONTH', step)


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
    see('THIS MONTH', 'back on Home after restoring')


def waiting_jobs():
    """Ids of this app's waiting jobs. Newer Android puts a name before the #."""
    out = adb('shell', 'dumpsys', 'jobscheduler')
    ids = set()
    for line in out.splitlines():
        line = line.strip()
        if line.startswith('JOB') and PKG in line:
            found = re.search(r'#?u\d+a\d+/\d+', line)
            if found:
                ids.add(found.group(0))
    return len(ids)


def tap_field(index, text):
    """Types into the indexed Flutter text field in the open dialog."""
    boxes = re.findall(r'<node [^>]*class="android.widget.EditText"[^>]*>', screen())
    if len(boxes) <= index:
        print(screen()[:12000])
        fail('text field index ' + str(index) + ' not found')
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', boxes[index])
    if not bounds:
        fail('text field bounds not available for index ' + str(index))
    x1, y1, x2, y2 = map(int, bounds.groups())
    adb('shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2))
    time.sleep(2)
    adb('shell', 'input', 'text', text)
    time.sleep(2)


def add_and_edit_card():
    """A card can be saved, opened again and changed."""
    tap('Add financial account', 'adding an account')
    tap('Add credit card', 'credit card')
    tap_field(0, 'Testcard')
    tap_field(2, '500')
    tap_field(3, '1000')
    tap('Save', 'card saved')
    see('Testcard', 'card in the list')
    tap('Testcard', 'opening the card')
    see('Edit credit card', 'card can be edited')
    tap('Save', 'card saved again')
    see('Testcard', 'card still there')


def bill_schedules_reminders():
    """A bill due next month must leave three reminders waiting."""
    before = waiting_jobs()
    tap('Add bill', 'new bill')
    tap_field(0, 'Testbill')
    tap_field(1, '500')
    # Back closes the keyboard only. Without a keyboard it would close the dialog.
    if 'mInputShown=true' in adb('shell', 'dumpsys', 'input_method'):
        adb('shell', 'input', 'keyevent', '4')
    time.sleep(2)
    tap('Due ', 'due date')
    tap('Next month', 'next month')
    tap('15', 'the 15th')
    tap('OK', 'date chosen')
    tap('Save', 'bill saved')
    see('Testbill', 'bill in the list')
    time.sleep(5)
    after = waiting_jobs()
    if after < before + 3:
        out = adb('shell', 'dumpsys', 'jobscheduler')
        print('\n'.join([l for l in out.splitlines() if PKG in l][:60]))
        fail(f'reminders were not scheduled: {before} jobs before, {after} after')
    print(f'ok: reminders waiting ({before} -> {after})')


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
            bill_schedules_reminders()
            adb('shell', 'input', 'keyevent', '4')
            return
    fail('the test reminder never appeared')


def app_lock():
    """Turns the lock on, restarts, and unlocks with the phone's PIN."""
    adb('shell', 'locksettings', 'set-pin', '1234')
    start_app()
    see('THIS MONTH', 'start with a PIN set')
    tap('More', 'More tab')
    tap('Settings', 'settings')
    tap('App lock', 'asking to turn the lock on')
    type_in('1234')
    for _ in range(8):
        nodes = re.findall(r'<node [^>]*>', screen())
        if any('content-desc="App lock' in n and 'checked="true"' in n for n in nodes):
            print('ok: lock turned on')
            break
        time.sleep(2)
    else:
        print(screen()[:20000])
        fail('the lock switch did not turn on')
    start_app()
    # Wait for the PIN question itself: an empty screen proves nothing.
    see('Unlock to continue', 'PIN asked after a restart')
    if 'THIS MONTH' in screen():
        print(screen()[:20000])
        fail('records visible while locked')
    type_in('1234')
    see('THIS MONTH', 'unlocked')
    adb('shell', 'locksettings', 'clear', '--old', '1234')
    start_app()
    see('My Finance is locked', 'stays locked when the phone PIN is removed')
    if 'THIS MONTH' in screen():
        print(screen()[:20000])
        fail('records visible without a phone PIN')


def start_app():
    adb('shell', 'am', 'force-stop', PKG)
    adb('logcat', '-c')
    adb('shell', 'am', 'start', '-W', '-n', PKG + '/.MainActivity')
    alive('start', 8)


def upgrade_core_to_gemini(gemini_apk):
    """The Gemini flavor must update the core app without splitting its data."""
    core_apk = 'finance-app-core.apk'
    adb('uninstall', PKG, check=False)
    adb('install', core_apk)
    start('core variant before Gemini upgrade')
    tap('More', 'More tab before Gemini upgrade')
    tap('Credit cards', 'credit cards before Gemini upgrade')
    add_and_edit_card()
    adb('shell', 'input', 'keyevent', '4')
    tap('Home', 'Home tab before Gemini upgrade')
    adb('install', '-r', gemini_apk)
    start('Gemini APK upgrades the core app')
    tap('More', 'More tab after Gemini upgrade')
    tap('Credit cards', 'credit cards after Gemini upgrade')
    see('Testcard', 'financial account data survives the variant upgrade')


def main():
    apk, older = sys.argv[1], sys.argv[2:]
    if 'gemini' in apk and os.path.exists('finance-app-core.apk'):
        upgrade_core_to_gemini(apk)
    for old in older:
        adb('uninstall', PKG, check=False)
        adb('install', old)
        start('old version ' + old, expect_home=False)
        adb('install', '-r', apk)
        start('update over ' + old)
    adb('uninstall', PKG, check=False)
    adb('install', apk)
    start('fresh install')
    adb('shell', 'pm', 'grant', PKG, 'android.permission.READ_SMS')
    start('second start')
    tap('More', 'More tab')
    tap('Email receipts', 'email receipts')
    see('Read receipt', 'email receipt screen')
    adb('shell', 'input', 'keyevent', '4')
    tap('Activity', 'Activity tab')
    see('Transactions', 'Activity screen')
    tap('Reports', 'Reports tab')
    see('THIS MONTH', 'Reports screen')
    tap('Previous month', 'month before')
    see('MONTH ', 'earlier report')
    see('Compared with', 'comparison')
    tap('Next month', 'back to this month')
    see('THIS MONTH', 'current report again')
    tap('More', 'More tab')
    tap('AI Financial Advisor', 'AI Financial Advisor tile')
    see('AI Financial Advisor', 'Advisor screen')
    see('On-device language model', 'checking Gemini bridge')
    time.sleep(3)
    if 'gemini' in sys.argv[1]:
        if 'The API 24 core build' in screen():
            fail('Gemini bridge was not packaged in the Gemini APK')
    else:
        if 'The API 24 core build' not in screen():
            fail('core APK did not show its API 24 / built-in AI fallback disclosure')
        print('ok: core APK has no Gemini dependency')
    see('Ask the built-in offline Advisor', 'built-in offline engine')
    see('Financial Intelligence', 'expanded Financial Intelligence section')
    see('Transfers between accounts', 'transfer intelligence section')
    see('Debt and repayment position', 'debt intelligence section')
    see('Spending trends and budget pressure', 'spending trends section')
    see('Unusual expense amounts', 'unusual spending review section')
    adb('shell', 'input', 'keyevent', '4')
    tap('Credit cards', 'accounts')
    see('No financial accounts', 'accounts screen')
    add_and_edit_card()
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
