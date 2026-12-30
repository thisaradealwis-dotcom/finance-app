import 'package:flutter/material.dart';

import '../store.dart';

/// Explains the no-server family-sharing model and stores the user's opt-in.
///
/// This is a consent/readiness screen only. It deliberately does not claim
/// that QR pairing or nearby transfer is operational until the authenticated
/// peer-to-peer transport and encrypted workspace exchange are implemented.
class FamilySharingSetupScreen extends StatefulWidget {
  const FamilySharingSetupScreen({super.key, required this.store});

  final Store store;

  @override
  State<FamilySharingSetupScreen> createState() =>
      _FamilySharingSetupScreenState();
}

class _FamilySharingSetupScreenState extends State<FamilySharingSetupScreen> {
  bool _loading = true;
  bool _enabled = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    try {
      final value = await widget.store.readEncryptedPrivateSetting(
        'family_sharing_enabled',
      );
      if (!mounted) return;
      setState(() {
        _enabled = value == 'true';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not read the saved family-sharing preference.';
      });
    }
  }

  Future<void> _setEnabled(bool value) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.writeEncryptedPrivateSetting(
        'family_sharing_enabled',
        value ? 'true' : 'false',
      );
      if (!mounted) return;
      setState(() {
        _enabled = value;
        _saving = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save this setting. Your previous choice is unchanged.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Family sharing')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF3F4),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.family_restroom_rounded, size: 30,
                      color: Color(0xFF087F8C)),
                  SizedBox(height: 10),
                  Text('Share with family. Keep control of your data.',
                      style: TextStyle(fontSize: 19,
                          fontWeight: FontWeight.w800)),
                  SizedBox(height: 8),
                  Text(
                    'The planned family-sharing system will work without a '
                    'Finance App cloud server. Your financial records will '
                    'stay encrypted on each device and will be exchanged '
                    'directly or through an encrypted backup file.',
                    style: TextStyle(height: 1.45),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile(
                value: _enabled,
                onChanged: _loading || _saving ? null : _setEnabled,
                title: const Text('Enable family-sharing setup',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(_loading
                    ? 'Loading your saved choice…'
                    : _enabled
                        ? 'Your preference is on. This does not connect another device yet.'
                        : 'Off. No family-sharing setup is enabled.'),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 18),
            const Text('How it will work',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            const _FamilyStep(
              icon: Icons.qr_code_2_rounded,
              title: '1. Invite with a QR code',
              detail: 'The owner creates a short-lived invitation. The other '
                  'person scans it and must explicitly accept.',
              why: 'The QR code makes joining simple. It will not contain '
                  'transactions, passwords or encryption keys.',
              status: 'In development',
            ),
            const _FamilyStep(
              icon: Icons.bluetooth_connected_rounded,
              title: '2. Connect devices nearby',
              detail: 'Paired devices will exchange encrypted information '
                  'directly using a nearby connection.',
              why: 'This avoids storing readable financial records on an '
                  'external server. Both devices may need to be nearby.',
              status: 'In development',
            ),
            const _FamilyStep(
              icon: Icons.folder_zip_outlined,
              title: '3. Exchange encrypted backups',
              detail: 'Where a direct connection is unavailable, members '
                  'will be able to exchange encrypted backup files.',
              why: 'This provides a manual transfer route without live '
                  'cloud synchronisation.',
              status: 'Encrypted backup foundation',
            ),
            const SizedBox(height: 18),
            const Text('Permissions: what and why',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            const _PermissionExplanation(
              icon: Icons.camera_alt_outlined,
              title: 'Camera',
              detail: 'Needed only when scanning a family invitation QR code. '
                  'Android will ask when you choose Scan invitation.',
            ),
            const _PermissionExplanation(
              icon: Icons.bluetooth_outlined,
              title: 'Nearby devices',
              detail: 'Will be requested only when you start a nearby device '
                  'connection. It is needed to find and communicate with the '
                  'other phone.',
            ),
            const _PermissionExplanation(
              icon: Icons.folder_open_outlined,
              title: 'Choose a backup file',
              detail: 'Android file picker access is used when you choose to '
                  'export or import a backup. The app will not request broad '
                  'storage access.',
            ),
            const SizedBox(height: 18),
            const Text(
              'Important: this switch saves your preference only. QR joining '
              'and nearby encrypted transfer are not active yet. The app will '
              'not request camera or nearby-device permissions until the '
              'related feature is ready and you start that action.',
              style: TextStyle(color: Color(0xFF758398), height: 1.45,
                  fontSize: 12),
            ),
          ],
        ),
      );
}

class _FamilyStep extends StatelessWidget {
  const _FamilyStep({
    required this.icon,
    required this.title,
    required this.detail,
    required this.why,
    required this.status,
  });

  final IconData icon;
  final String title;
  final String detail;
  final String why;
  final String status;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 9),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(icon, color: const Color(0xFF087F8C)),
                const SizedBox(width: 10),
                Expanded(child: Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w800))),
              ]),
              const SizedBox(height: 8),
              Text(detail, style: const TextStyle(height: 1.4)),
              const SizedBox(height: 6),
              Text('Why: $why',
                  style: const TextStyle(fontSize: 12,
                      color: Color(0xFF758398), height: 1.4)),
              const SizedBox(height: 8),
              Text(status, style: const TextStyle(fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF087F8C))),
            ],
          ),
        ),
      );
}

class _PermissionExplanation extends StatelessWidget {
  const _PermissionExplanation({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, color: const Color(0xFF087F8C)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(detail, style: const TextStyle(height: 1.4)),
      );
}
