"""Starts the app on an emulator and opens its screens. Fails on a crash."""
import json
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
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
    print(screen()[:20000])
    fail(f'{step}: "{label}" is not on the screen')


def is_home(xml):
    return 'MONTH OVERVIEW' in xml or 'THIS MONTH' in xml


def see_home(step):
    for attempt in range(8):
        for label in ('MONTH OVERVIEW', 'THIS MONTH'):
            at = find(label)
            if at:
                print('ok:', step)
                return at
        time.sleep(1)
    print(screen()[:20000])
    fail(f'{step}: home screen marker was not found')


def tap(label, step):
    x, y = see(label, step)
    adb('shell', 'input', 'tap', str(x), str(y))
    alive(step, 3)


def unlock_if_needed():
    """Authenticates the synthetic emulator PIN required for database access."""
    for attempt in range(10):
        xml = screen()
        if is_home(xml):
            return
        has_pin_field = 'android.widget.EditText' in xml
        mentions_pin = 'PIN' in xml or 'pin' in xml.lower()
        system_credential_ui = any(
            package in xml
            for package in ('com.android.settings', 'com.android.systemui',
                            'com.android.keyguard')
        )
        # FLAG_SECURE can prevent UIAutomator from exposing the credential
        # activity. The test device has a known synthetic PIN, so also submit
        # it on timed fallback attempts when the app has not reached its home
        # screen. Sending input while no credential field is focused is inert.
        if (system_credential_ui or (has_pin_field and mentions_pin) or
                attempt in (2, 5, 8)):
            adb('shell', 'input', 'text', '1234')
            adb('shell', 'input', 'keyevent', '66')
            time.sleep(2)
        else:
            time.sleep(1)


def start(step, expect_home=True):
    adb('shell', 'am', 'force-stop', PKG)
    # Android may restart logd during emulator/app transitions. Clearing logcat
    # is diagnostic hygiene, not a prerequisite for the launch smoke test.
    # Do not fail a valid install/launch solely because logd is unavailable.
    adb('logcat', '-c', check=False)
    adb('shell', 'am', 'start', '-W', '-n', PKG + '/.MainActivity')
    alive(step, 2)
    if expect_home:
        unlock_if_needed()
        see_home(step)
    else:
        print('ok: legacy APK installed and launched (' + step + ')')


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
    tap('Remember on this phone', 'remembering the statement password')
    type_in('test123')
    see('Check before saving', 'preview before saving')
    tap('Save', 'saving the statement')
    see('Sampath card: totals checked', 'statement saved')
    tap('Choose statement PDF', 'choosing the same statement again')
    if not find('made-up-statement'):
        tap('Show roots', 'file places again')
        tap('Downloads', 'Downloads folder again')
    tap('made-up-statement', 'picking the same statement again')
    see('Check before saving', 'opening the statement with the remembered password')
    tap('Cancel', 'leaving the second import unsaved')
    tap('Forget saved passwords', 'forgetting the remembered password')
    see('Saved passwords removed', 'remembered password removed')
    adb('shell', 'input', 'keyevent', '4')


def choose_backup():
    if not find('finance-backup-'):
        tap('Show roots', 'file places')
        tap('Downloads', 'Downloads folder')
    tap('finance-backup-', 'picking the encrypted backup')


def backup_file():
    """Creates, verifies and restores a passphrase-protected encrypted backup."""
    passphrase = 'qa-recovery-passphrase-2026'
    tap('Backup and export', 'backup menu')
    tap('Save encrypted backup', 'save encrypted backup')
    see('Protect your backup', 'recovery passphrase dialog')
    tap_field(0, passphrase)
    tap_field(1, passphrase)
    tap('Create backup', 'creating encrypted backup')
    if find('SAVE'):
        tap('SAVE', 'choosing where to save')
    else:
        tap('Save', 'choosing where to save')
    saved = adb('shell', 'ls', '/sdcard/Download')
    if 'finance-backup-' not in saved:
        fail('encrypted backup file was not written: ' + saved)
    print('ok: encrypted backup file written')

    tap('Backup and export', 'backup menu for verification')
    tap('Verify encrypted backup', 'verify encrypted backup')
    choose_backup()
    see('Unlock backup', 'backup passphrase prompt')
    tap_field(0, passphrase)
    tap('Unlock', 'unlocking backup for verification')
    see('Backup verified', 'backup authentication and integrity')
    tap('Close', 'closing backup verification')

    tap('Backup and export', 'backup menu for restore')
    tap('Restore encrypted backup', 'restore encrypted backup')
    choose_backup()
    see('Unlock backup', 'restore passphrase prompt')
    tap_field(0, passphrase)
    tap('Unlock', 'unlocking backup for restore')
    see('Restore encrypted backup?', 'restore confirmation')
    tap('Restore', 'merging encrypted backup')
    see_home('back on Home after encrypted restore')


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
    """Types into the text box number [index] of the open dialog."""
    boxes = re.findall(r'<node [^>]*class="android.widget.EditText"[^>]*>', screen())
    if len(boxes) <= index:
        print(screen()[:4000])
        fail('text box not found')
    x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', boxes[index]).groups())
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
    """Turns the app lock on, restarts, and unlocks with the phone's PIN."""
    start_app()
    see_home('start with a PIN set')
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
    start_app(unlock=False)
    time.sleep(4)
    if is_home(screen()):
        print(screen()[:20000])
        fail('records visible while locked')
    type_in('1234')
    see_home('unlocked')
    adb('shell', 'locksettings', 'clear', '--old', '1234')


def start_app(unlock=True):
    adb('shell', 'am', 'force-stop', PKG)
    adb('logcat', '-c')
    adb('shell', 'am', 'start', '-W', '-n', PKG + '/.MainActivity')
    alive('start', 8)
    if unlock:
        unlock_if_needed()


def share_email(mode, approve=False, duplicate=False):
    """A shared receipt is reviewed first, saved only on approval, and deduplicated."""
    receipt = (
        "PickMe Trip Receipt\n"
        "Trip ID - 1000000002\n"
        "March 6, 2026\n"
        "FLASH\n"
        "Estimated Fare LKR 200.00\n"
        "Actual Fare LKR 250.00\n"
        "Total Trip Fare LKR 250.00\n"
        "Paid Amount LKR 190.50\n"
        "Cash LKR 190.50"
    )
    if mode == 'cold':
        adb('shell', 'am', 'force-stop', PKG)
    adb(
        'shell', 'am', 'start', '-W',
        '-a', 'android.intent.action.SEND',
        '-t', 'text/plain',
        '--es', 'android.intent.extra.TEXT', receipt,
        '-n', PKG + '/.MainActivity',
    )
    alive('shared email ' + mode, 8)
    if duplicate:
        see('This receipt was already added.', 'duplicate share is recognised')
        if find('Add expense'):
            fail('duplicate receipt still offers an Add expense action')
    else:
        see('Add expense', mode + ' share opens receipt review')
        if approve:
            tap('Add expense', 'user approves the shared receipt')
            see('Added to your records.', 'approved receipt is saved')
        else:
            print('ok: shared receipt is awaiting explicit approval (' + mode + ')')
    adb('shell', 'input', 'keyevent', '4')
    alive('close shared receipt review ' + mode, 3)
    tap('Activity', 'checking shared receipt ledger state')
    time.sleep(2)
    if approve:
        see('PickMe delivery', 'approved receipt appears in the ledger')
    elif duplicate:
        see('PickMe delivery', 'existing approved receipt remains in the ledger')
    elif find('PickMe delivery'):
        fail('shared receipt was saved before user approval')
    else:
        print('ok: unapproved shared receipt was not saved')
    tap('Home', 'returning Home after share verification')


def verify_email_export_privacy():
    script = (ROOT / 'tool/email_export/Code.gs').read_text()
    email_ui = (ROOT / 'lib/screens/email_screen.dart').read_text()
    # Accept the previous warning wording and the current explicit warning.
    # When the exporter contains an optional Gemini path, the UI must clearly
    # tell users not to configure its key; the current copy also identifies
    # that email content could otherwise be sent to an external AI service.
    safe_warning = (
        'keep its GEMINI_KEY unset' in email_ui
        or (
            'Do not configure GEMINI_KEY' in email_ui
            and 'external AI service' in email_ui
        )
    )
    if 'GEMINI_KEY' in script and not safe_warning:
        raise RuntimeError('The app must clearly warn users not to enable the Apps Script cloud-AI path')
    print('ok: app warns users to keep optional email-export cloud AI disabled')


def main():
    verify_email_export_privacy()
    apk, older = sys.argv[1], sys.argv[2:]
    # The app requires a secure device credential even when optional app lock
    # is disabled, because Android Keystore protects the database key.
    adb('shell', 'locksettings', 'set-pin', '1234', check=False)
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
    tap('I understand the Google Drive export is not end-to-end encrypted.', 'acknowledging Drive export warning')
    adb('push', 'tool/made-up-email.json', '/sdcard/Download/made-up-email.json')
    tap('Import email file', 'importing the synthetic Google Script export')
    if not find('made-up-email'):
        tap('Show roots', 'file locations for email export')
        tap('Downloads', 'Downloads folder for synthetic email export')
    tap('made-up-email', 'selecting synthetic email export')
    see('File made on', 'Google Script email export imported')
    tap('Senders awaiting approval: 2', 'reviewing new email sender')
    tap('Approve', 'approving synthetic sender')
    tap('Words just before the amount', 'entering a local sender reading rule')
    type_in('Total paid')
    tap('Accept rule', 'accepting local sender reading rule')
    adb('shell', 'input', 'keyevent', '4')
    see('Made-up shop', 'locally parsed receipt shown')
    tap('Add all safe receipts', 'explicitly approving synthetic receipt')
    see('Added 2 records.', 'synthetic receipt saved after approval')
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
    tap('Credit cards', 'accounts')
    see('No financial accounts', 'accounts screen')
    add_and_edit_card()
    adb('shell', 'input', 'keyevent', '4')
    tap('Debt payoff plan', 'debt plan')
    see('Testcard', 'debt plan shows the saved card')
    adb('shell', 'input', 'keyevent', '4')
    tap('More', 'More tab after debt plan')
    tap('Spending observations', 'offline financial advisor')
    see('Private, on-device analysis', 'advisor uses local financial data')
    adb('shell', 'input', 'keyevent', '4')
    tap('More', 'More tab for bill matching')
    tap('Bills to match', 'bill matching review')
    see('Bills to match', 'bill matching screen opens')
    adb('shell', 'input', 'keyevent', '4')
    tap('Tax report', 'tax report')
    see('Tax report', 'tax screen')
    adb('shell', 'input', 'keyevent', '4')
    share_email('warm')
    share_email('cold', approve=True)
    share_email('warm', duplicate=True)
    import_statement()
    backup_file()
    reminder()
    tap('Messages', 'Messages tab')
    tap('Open SMS import', 'SMS import')
    tap('Read SMS', 'reading SMS')
    see('Weekly background scan unavailable', 'background SMS scanning stays disabled until encrypted staging is implemented')
    start('restart with background scanning disabled')
    app_lock()
    print('SMOKE TEST PASSED')


main()
