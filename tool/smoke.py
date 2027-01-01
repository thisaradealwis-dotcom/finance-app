"""Starts the app on an emulator and opens its screens. Fails on a crash."""
import re
import subprocess
import sys
import time

PKG = 'com.thisara.finance_app'
# Show each step as it happens, also when the run is stopped from outside.
sys.stdout.reconfigure(line_buffering=True)


def adb(*args, check=True):
    return subprocess.run(['adb', *args], check=check, capture_output=True, text=True,
                          timeout=180).stdout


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
    if not hits and label.isupper() and " " in label:
        # Older builds wrote some headings in capitals.
        low = label.lower()
        hits = [n for n, texts in nodes if any(t.lower().startswith(low) for t in texts)]
    if not hits:
        return None
    x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', hits[0]).groups())
    return (x1 + x2) // 2, (y1 + y2) // 2


def see(label, step):
    for attempt in range(14):
        at = find(label)
        if at:
            # A list that is still moving would put the tap on the wrong row.
            time.sleep(1)
            again = find(label)
            if again and again != at:
                time.sleep(2)
                again = find(label)
            if again:
                print('ok:', step)
                return again
            at = None
        if 2 <= attempt < 8:
            # It may be further down the list.
            adb('shell', 'input', 'swipe', '500', '1600', '500', '900', '300')
        elif attempt >= 8:
            # Or further up.
            adb('shell', 'input', 'swipe', '500', '900', '500', '1600', '300')
        time.sleep(2)
    print(screen()[:20000])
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
    tap('Remember on this phone', 'asking to keep the password')
    type_in('test123')
    see('Check before saving', 'preview before saving')
    tap('Save', 'saving the statement')
    see('Sampath card: totals checked', 'statement saved')
    # The kept password must open the same file without asking.
    tap('Choose statement PDF', 'choosing the file again')
    if not find('made-up-statement'):
        tap('Show roots', 'file places again')
        tap('Downloads', 'Downloads folder again')
    tap('made-up-statement', 'picking the statement again')
    see('Check before saving', 'opened with the saved password')
    tap('Cancel', 'leaving it unsaved')
    tap('Forget saved passwords', 'forgetting the password')
    see('Saved passwords removed', 'password removed')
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
    """Turns the lock on, restarts, and unlocks with the phone's PIN."""
    adb('shell', 'locksettings', 'set-pin', '1234')
    start_app()
    see('MONTH OVERVIEW', 'start with a PIN set')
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
    if 'month overview' in screen().lower():
        print(screen()[:20000])
        fail('records visible while locked')
    type_in('1234')
    see('MONTH OVERVIEW', 'unlocked')
    adb('shell', 'locksettings', 'clear', '--old', '1234')
    start_app()
    see('My Finance is locked', 'stays locked when the phone PIN is removed')
    if 'month overview' in screen().lower():
        print(screen()[:20000])
        fail('records visible without a phone PIN')


def see_part(text, step):
    """Waits for [text] anywhere on the screen, scrolling down then up."""
    for attempt in range(12):
        if text in screen():
            print('ok:', step)
            return
        if attempt < 6:
            adb('shell', 'input', 'swipe', '500', '1600', '500', '900', '300')
        else:
            adb('shell', 'input', 'swipe', '500', '900', '500', '1600', '300')
        time.sleep(2)
    print(screen()[:20000])
    fail(f'{step}: "{text}" is not on the screen')


def spending_total():
    for attempt in range(8):
        found = re.search(r'Spending recorded: LKR ([0-9,.]+)', screen())
        if found and found.group(1) != '0.00':
            print('ok: spending total', found.group(1))
            return found.group(1)
        adb('shell', 'input', 'swipe', '500', '900', '500', '1600', '300')
        time.sleep(2)
    print(screen()[:20000])
    fail('the tax card shows no spending')


def add_record(amount):
    tap('Add record', 'new record')
    tap_field(0, amount)
    if 'mInputShown=true' in adb('shell', 'dumpsys', 'input_method'):
        adb('shell', 'input', 'keyevent', '4')
    time.sleep(2)
    tap('Save', 'record saved')


def database_is_encrypted():
    adb('root', check=False)
    adb('wait-for-device')
    time.sleep(5)
    path = f'/data/data/{PKG}/databases/finance.db'
    head = adb('shell', f'od -An -tx1 -N15 {path}').split()
    if len(head) != 15:
        fail('could not read the database file: ' + str(head))
    if bytes.fromhex(''.join(head)) == b'SQLite format 3':
        fail('the database is not encrypted')
    print('ok: database file is encrypted')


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
        add_record('4321')
        adb('install', '-r', apk)
        start('update over ' + old)
        # A record written before the database was encrypted is still there.
        see_part('4,321.00', 'record kept after the update')
    adb('uninstall', PKG, check=False)
    adb('install', apk)
    start('fresh install')
    adb('shell', 'pm', 'grant', PKG, 'android.permission.READ_SMS')
    start('second start')
    database_is_encrypted()
    tap('Backup and export', 'home menu')
    tap('Customise Home', 'customising Home')
    see('Tick a card', 'card list')
    tap('Offers', 'ticking the offers card')
    adb('shell', 'input', 'keyevent', '4')
    tap('Offers', 'opening the new card')
    see('No offers saved', 'offers screen')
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
    tap('Tax report', 'tax report')
    see('Tax report', 'tax screen')
    tap('Fill from my records', 'filling tax from records')
    if find('Which of these are taxable'):
        tap('Cancel', 'closing the income list')
    else:
        see('No income records', 'no income for the year')
    adb('shell', 'input', 'keyevent', '4')
    tap('Bills to match', 'bills to match')
    see('Nothing is waiting', 'bills screen')
    adb('shell', 'input', 'keyevent', '4')
    tap('Spending observations', 'observations')
    see('Things to check', 'suggestions shown')
    adb('shell', 'input', 'keyevent', '4')
    tap('Freedom goals', 'goals')
    see('Emergency fund covers', 'goals screen')
    adb('shell', 'input', 'keyevent', '4')
    tap('Backup and export', 'backup screen')
    see('Save a backup file', 'backup actions')
    adb('shell', 'input', 'keyevent', '4')
    tap('Email receipts', 'email receipts')
    see('Read receipt', 'email receipt screen')
    adb('shell', 'input', 'keyevent', '4')
    adb('push', 'tool/made-up-email.json', '/sdcard/Download/made-up-email.json')
    tap('Import email file', 'importing the email file')
    if not find('made-up-email'):
        tap('Show roots', 'file places for email')
        tap('Downloads', 'Downloads folder for email')
    tap('made-up-email', 'picking the email file')
    see('File made on', 'email file read')
    see('PickMe ride', 'receipt shown from the file')
    tap('New senders: 1', 'reviewing a new sender')
    tap('Approve', 'approving the sender')
    tap('Accept rule', 'accepting the suggested rule')
    adb('shell', 'input', 'keyevent', '4')
    see('Made-up shop', 'receipt read by the accepted rule')
    adb('shell', 'input', 'keyevent', '4')
    import_statement()
    backup_file()
    reminder()
    tap('Home', 'Home before the background scan')
    spent = spending_total()
    # A made-up bank message for the scan to find.
    adb('emu', 'sms', 'send', '5550123', 'Made-up purchase of LKR 1500.00 at Testshop')
    time.sleep(5)
    tap('Messages', 'Messages tab')
    tap('Open SMS import', 'SMS import')
    tap('Read SMS', 'reading SMS')
    tap('I understand and authorise this app to process SMS on this device.', 'confirming SMS consent')
    tap('Continue', 'accepting SMS processing consent')
    tap('Weekly background scan', 'turning the weekly scan on')
    tap('Test background scan now', 'running the background scan')
    alive('after the background scan', 15)
    start('restart with the weekly scan on')
    # The background scan must never touch the records.
    if spending_total() != spent:
        fail('records changed after the background scan')
    print('ok: records kept after the background scan')
    database_is_encrypted()
    tap('Messages', 'Messages after the scan')
    tap('Open SMS import', 'SMS import after the scan')
    see_part('weekly background scan are waiting', 'scanned messages reached the app')
    adb('shell', 'input', 'keyevent', '4')
    tap('Home', 'back to Home')
    app_lock()
    print('SMOKE TEST PASSED')


main()
