import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../encrypted_backup_restorer.dart';
import '../backup_bundle.dart';
import '../store.dart';
import '../workspaces/family_transfer_qr.dart';
import '../workspaces/workspace_invite_payload.dart';

/// Offline encrypted backup exchange. QR matches a file; it is not identity
/// authentication and does not provide live multi-device synchronisation.
class FamilySharingSetupScreen extends StatefulWidget {
  const FamilySharingSetupScreen({super.key, required this.store});
  final Store store;
  @override
  State<FamilySharingSetupScreen> createState() => _FamilySharingSetupScreenState();
}

class _FamilySharingSetupScreenState extends State<FamilySharingSetupScreen> {
  static const _files = MethodChannel('finance/files');
  bool _enabled = false, _loading = true, _busy = false;
  String? _error, _qr, _fingerprint, _encryptedTransferText;
  DateTime? _expires;
  FamilyTransferQr? _transferQr;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final value = await widget.store.readEncryptedPrivateSetting('family_sharing_enabled');
      if (mounted) setState(() { _enabled = value == 'true'; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Could not read the saved preference.'; });
    }
  }

  Future<void> _toggle(bool value) async {
    setState(() { _busy = true; _error = null; });
    try {
      await widget.store.writeEncryptedPrivateSetting('family_sharing_enabled', value ? 'true' : 'false');
      if (mounted) setState(() {
        _enabled = value; _busy = false; _qr = null; _fingerprint = null; _expires = null; _transferQr = null; _encryptedTransferText = null;
      });
    } catch (_) {
      if (mounted) setState(() { _busy = false; _error = 'Could not save this setting.'; });
    }
  }

  Future<String?> _passphrase(bool exporting) async {
    final input = TextEditingController();
    var confirmed = false;
    try {
      return await showDialog<String>(context: context, barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
          title: Text(exporting ? 'Protect family transfer' : 'Unlock family transfer'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(exporting
              ? 'Create a passphrase with at least 12 characters. Share it separately from the QR and file.'
              : 'Enter the passphrase provided by the person who created this backup. This file contains the owner’s full backup and its records will be merged into this phone.'),
            const SizedBox(height: 12),
            TextField(controller: input, obscureText: true, autocorrect: false,
              enableSuggestions: false, decoration: const InputDecoration(labelText: 'Recovery passphrase')),
            CheckboxListTile(value: confirmed, contentPadding: EdgeInsets.zero,
              onChanged: (v) => refresh(() => confirmed = v == true),
              title: Text(exporting
                ? 'I will share my financial backup only with someone I trust.'
                : 'I agree to import the validated records into this phone.')),
            const Text('The passphrase is not placed in the QR code or saved by this screen.',
              style: TextStyle(fontSize: 12)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: confirmed && input.text.trim().length >= 12
              ? () => Navigator.pop(ctx, input.text) : null,
              child: Text(exporting ? 'Create file' : 'Continue')),
          ],
        )),
      );
    } finally { input.dispose(); }
  }

  Future<void> _export() async {
    if (!_enabled || _busy) return;
    final pass = await _passphrase(true);
    if (pass == null) return;
    setState(() { _busy = true; _error = null; _qr = null; _encryptedTransferText = null; });
    try {
      final data = await EncryptedBackupBundle.create(
        backup: await widget.store.backup(),
        readAttachment: widget.store.readBillBytes,
        recoveryPassphrase: pass,
      );
      final transferQr = await FamilyTransferQr.create(
        encryptedFile: data,
        now: DateTime.now(),
      );
      final qr = transferQr.toUri().toString();
      final saved = await _files.invokeMethod<bool>('save', {
        'name': 'finance-family-transfer.json', 'text': utf8.decode(data),
      });
      if (!mounted) return;
      setState(() { _busy = false; _qr = saved == true ? qr : null; _encryptedTransferText = saved == true ? utf8.decode(data) : null; });
      if (saved == true) _message('Encrypted file saved. Show the QR to the recipient.');
    } on PlatformException {
      _fail('Could not save the encrypted file. Try another location.');
    } on FormatException catch (e) {
      _fail(e.message);
    } catch (_) { _fail('Could not create the encrypted backup.'); }
  }

  Future<void> _shareEncryptedFile() async {
    final text = _encryptedTransferText;
    if (!_enabled || _busy || text == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      await _files.invokeMethod<bool>('share', {'text': text});
      if (mounted) _message('Choose Quick Share, Bluetooth or another trusted transfer method.');
    } on PlatformException {
      _fail('Could not open Android sharing. The encrypted file remains saved; share it from Files instead.');
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    if (!_enabled || _busy) return;
    setState(() { _transferQr = null; _fingerprint = null; _expires = null; });
    final uri = await Navigator.of(context).push<Uri>(
      MaterialPageRoute(builder: (_) => const _InviteScanner()));
    if (!mounted || uri == null) return;
    final transferQr = FamilyTransferQr.parse(uri, now: DateTime.now());
    if (transferQr == null) {
      _message('This transfer QR is expired or invalid.'); return;
    }
    setState(() {
      _transferQr = transferQr;
      _fingerprint = transferQr.fingerprint;
      _expires = transferQr.expiresAt;
    });
    _message('QR recognised. Choose the encrypted file shared by the owner.');
  }

  Future<void> _import() async {
    if (!_enabled || _busy || _fingerprint == null) return;
    final transferQr = _transferQr;
    if (transferQr == null || transferQr.isExpired(DateTime.now())) {
      setState(() { _transferQr = null; _fingerprint = null; _expires = null; });
      _message('Invitation expired. Ask the owner for a new QR.'); return;
    }
    final pass = await _passphrase(false);
    if (pass == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      final text = await _files.invokeMethod<String>('open');
      if (text == null) { if (mounted) setState(() => _busy = false); return; }
      final bytes = utf8.encode(text);
      if (!await transferQr.matchesFile(bytes)) {
        throw const FormatException('This file does not match the scanned QR code.');
      }
      final decoded = await EncryptedBackupBundle.open(encryptedBundle: bytes, recoveryPassphrase: pass);
      // Stage and authenticate attachments, avoid filename collisions, then
      // merge all records in one database transaction with rollback cleanup.
      final count = await EncryptedBackupRestorer.restore(
        store: widget.store,
        bundle: decoded,
      );
      if (mounted) setState(() { _busy = false; _transferQr = null; _fingerprint = null; _expires = null; });
      _message('Import complete. ' + count.toString() + ' records added or updated.');
    } on FormatException catch (e) {
      _fail(e.message);
    } on PlatformException {
      _fail('Could not open the selected file.');
    } catch (_) {
      _fail('Import failed. Existing records were not replaced.');
    }
  }

  void _message(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }
  void _fail(String s) { if (mounted) setState(() { _busy = false; _error = s; }); }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Encrypted backup & family transfer')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const _InfoCard(),
      const SizedBox(height: 12),
      Card(child: SwitchListTile(value: _enabled, onChanged: _loading || _busy ? null : _toggle,
        title: const Text('Enable encrypted backup exchange'),
        subtitle: Text(_loading ? 'Loading…' : _enabled ? 'On. Encrypted transfers are enabled.' : 'Off. Transfers are disabled.'))),
      if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
      FilledButton.icon(onPressed: !_enabled || _busy ? null : _export,
        icon: const Icon(Icons.qr_code_2), label: const Text('Create encrypted family transfer')),
      if (_qr != null) Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
        const Text('Show this QR to the recipient', style: TextStyle(fontWeight: FontWeight.bold)),
        QrImageView(data: _qr!, size: 230),
        const Text('Valid for 24 hours. The QR matches one encrypted file and contains no financial data or passphrase.',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
      ]))),
      if (_encryptedTransferText != null)
        FilledButton.icon(
          onPressed: _busy ? null : _shareEncryptedFile,
          icon: const Icon(Icons.share_rounded),
          label: const Text('Share file to another phone'),
        ),
      OutlinedButton.icon(onPressed: !_enabled || _busy ? null : _scan,
        icon: const Icon(Icons.qr_code_scanner), label: const Text('Scan family transfer QR')),
      if (_fingerprint != null) ...[
        Card(child: ListTile(title: const Text('Transfer QR recognised'),
          subtitle: Text('Expires: ' + _expires!.toLocal().toString()))),
        FilledButton.icon(onPressed: _busy ? null : _import,
          icon: const Icon(Icons.file_open), label: const Text('Choose encrypted family file')),
      ],
      if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
      const SizedBox(height: 18),
      const Text('What and why', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const _Step(title: '1. Encrypt on this phone', detail: 'Transactions and bill photos are encrypted using a recovery passphrase. Share the passphrase separately.'),
      const _Step(title: '2. Match with QR', detail: 'The QR contains a temporary token, expiry and file fingerprint. It helps prevent importing the wrong file.'),
      const _Step(title: '3. Share the file', detail: 'Use Android Quick Share, Bluetooth or USB. The receiving phone verifies and decrypts the file before importing.'),
      const _Step(title: '4. Automatic live sync', detail: 'Not available. Each phone keeps its own copy; members exchange updated encrypted files manually. Live remote sync needs a reachable peer or signalling service.'),
      const SizedBox(height: 12),
      const Text('Permissions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const ListTile(leading: Icon(Icons.camera_alt_outlined), title: Text('Camera'),
        subtitle: Text('Requested only when you tap Scan family transfer QR.')),
      const ListTile(leading: Icon(Icons.folder_open_outlined), title: Text('File picker'),
        subtitle: Text('Opens only when you create or import a transfer. No broad storage permission is needed.')),
      const Text('Important: this is encrypted whole-backup exchange, not a shared live ledger. It currently has no per-account sharing roles or remote revocation. The QR does not verify identity or grant access by itself. Share the file and passphrase only with people you trust.',
        style: TextStyle(color: Color(0xFF758398), height: 1.45, fontSize: 12)),
    ]),
  );
}

class _InviteScanner extends StatefulWidget {
  const _InviteScanner();
  @override
  State<_InviteScanner> createState() => _InviteScannerState();
}
class _InviteScannerState extends State<_InviteScanner> {
  bool _handled = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan family transfer QR')),
    body: MobileScanner(onDetect: (capture) {
      if (_handled) return;
      for (final barcode in capture.barcodes) {
        final uri = Uri.tryParse(barcode.rawValue ?? '');
        if (uri != null && WorkspaceInvitePayload.tokenFromUri(uri) != null) {
          _handled = true; Navigator.of(context).pop(uri); return;
        }
      }
    }),
  );
}
class _InfoCard extends StatelessWidget {
  const _InfoCard();
  @override
  Widget build(BuildContext context) => const Card(
    color: Color(0xFFEAF3F4),
    child: Padding(padding: EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.family_restroom, color: Color(0xFF087F8C), size: 30),
      SizedBox(height: 8),
      Text('Share with family. Keep control of your data.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      SizedBox(height: 8),
      Text('No Finance App server is used. Create an encrypted backup here, share it using Quick Share, Bluetooth or USB, then the other person scans your QR, selects the matching file and enters the recovery passphrase you share separately. Each bill photo can be up to 5 MB, and the complete encrypted transfer is limited to 12 MB.', style: TextStyle(height: 1.45)),
    ])),
  );
}
class _Step extends StatelessWidget {
  const _Step({required this.title, required this.detail});
  final String title, detail;
  @override
  Widget build(BuildContext context) => Card(child: ListTile(
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: Text(detail, style: const TextStyle(height: 1.4)),
  ));
}
