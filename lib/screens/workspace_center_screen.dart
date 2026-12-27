import 'package:flutter/material.dart';

/// UI/UX prototype for the planned local-first personal and family workspace
/// model. This screen is intentionally presentation-only: it does not create
/// workspaces, invite members, upload data, or synchronise financial records.
class WorkspaceCenterScreen extends StatefulWidget {
  const WorkspaceCenterScreen({super.key});

  @override
  State<WorkspaceCenterScreen> createState() => _WorkspaceCenterScreenState();
}

class _WorkspaceCenterScreenState extends State<WorkspaceCenterScreen> {
  int _selectedTab = 0;

  static const _ink = Color(0xFF172B4D);
  static const _muted = Color(0xFF758398);
  static const _teal = Color(0xFF087F8C);
  static const _line = Color(0xFFE7EDF2);

  void _showPlanned(String feature) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(feature),
        content: const Text(
          'This is a UI preview only. The secure workspace, invitation, '
          'Google Drive and synchronisation services are not connected yet. '
          'No data will be shared or uploaded from this screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Understood'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Workspace & sharing'),
            Text(
              'PERSONAL DATA CONTROL',
              style: TextStyle(
                fontSize: 9,
                letterSpacing: 1.2,
                color: _muted,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          _PrototypeNotice(),
          const SizedBox(height: 16),
          _SectionHeading(
            title: 'Your workspaces',
            subtitle: 'Keep personal records separate from shared family finances.',
          ),
          const SizedBox(height: 10),
          _WorkspaceCard(
            icon: Icons.person_rounded,
            title: 'Personal workspace',
            description: 'Private financial records on this phone.',
            status: 'CURRENT',
            active: true,
            onTap: () => setState(() => _selectedTab = 0),
          ),
          const SizedBox(height: 10),
          _WorkspaceCard(
            icon: Icons.people_alt_rounded,
            title: 'Family workspace',
            description: 'A separate space for records you choose to share.',
            status: 'PLANNED',
            active: false,
            onTap: () => _showPlanned('Family workspace'),
          ),
          const SizedBox(height: 22),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('Overview'), icon: Icon(Icons.dashboard_outlined)),
              ButtonSegment(value: 1, label: Text('Members'), icon: Icon(Icons.group_outlined)),
              ButtonSegment(value: 2, label: Text('Devices'), icon: Icon(Icons.devices_outlined)),
            ],
            selected: {_selectedTab},
            onSelectionChanged: (value) => setState(() => _selectedTab = value.first),
          ),
          const SizedBox(height: 16),
          if (_selectedTab == 0) _overview(context),
          if (_selectedTab == 1) _members(context),
          if (_selectedTab == 2) _devices(context),
          const SizedBox(height: 20),
          _SectionHeading(
            title: 'Implementation status',
            subtitle: 'Visible development stages for contributors and testers.',
          ),
          const SizedBox(height: 10),
          const _RoadmapItem(
            number: '01',
            title: 'Workspace data model',
            detail: 'Personal and family workspace boundaries.',
            state: 'DESIGN',
          ),
          const _RoadmapItem(
            number: '02',
            title: 'Membership and permissions',
            detail: 'Invitations, roles, device identity and revocation.',
            state: 'PLANNED',
          ),
          const _RoadmapItem(
            number: '03',
            title: 'Encrypted synchronisation',
            detail: 'Offline queue, change history and conflict review.',
            state: 'PLANNED',
          ),
          const _RoadmapItem(
            number: '04',
            title: 'Encrypted Drive backup',
            detail: 'Automatic backup generations and restore.',
            state: 'PLANNED',
          ),
          const SizedBox(height: 14),
          const Text(
            'Prototype only. Existing personal finance functions continue to use the current local database. '
            'Family sharing, cloud sync and automatic Google Drive backup are not available yet.',
            style: TextStyle(color: _muted, fontSize: 11, height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _overview(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _StatusPanel(
        icon: Icons.phone_android_rounded,
        title: 'This phone is the primary data store',
        description: 'Your finance app continues to work locally, including when there is no internet connection.',
        label: 'LOCAL',
        color: Color(0xFF16845B),
      ),
      const SizedBox(height: 10),
      _StatusPanel(
        icon: Icons.sync_rounded,
        title: 'Family synchronisation',
        description: 'Encrypted change sharing between approved family devices is not connected yet.',
        label: 'NOT CONNECTED',
        color: Color(0xFF9A6A16),
        actionLabel: 'View planned flow',
        onAction: () => _showPlanned('Encrypted family synchronisation'),
      ),
      const SizedBox(height: 10),
      _StatusPanel(
        icon: Icons.cloud_done_outlined,
        title: 'Google Drive backup',
        description: 'Encrypted manual backup and restore are available locally. Automatic Drive upload is a future stage.',
        label: 'MANUAL ONLY',
        color: Color(0xFF9A6A16),
        actionLabel: 'View backup plan',
        onAction: () => _showPlanned('Automatic Google Drive backup'),
      ),
      const SizedBox(height: 10),
      const _PermissionPreview(),
    ],
  );

  Widget _members(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _SectionHeading(
        title: 'Family members',
        subtitle: 'Only invited members should receive access to the family workspace.',
      ),
      const SizedBox(height: 10),
      const _MemberTile(
        initials: 'YO',
        name: 'You',
        detail: 'Workspace owner · This device',
        role: 'OWNER',
      ),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.person_add_alt_1_rounded, color: _teal, size: 28),
            const SizedBox(height: 8),
            const Text('Invite a family member', style: TextStyle(fontWeight: FontWeight.w800, color: _ink)),
            const SizedBox(height: 5),
            const Text(
              'The planned flow verifies the person and their device, then grants access only to the selected workspace.',
              style: TextStyle(color: _muted, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _showPlanned('Invite family member'),
              icon: const Icon(Icons.qr_code_2_rounded),
              label: const Text('Preview invitation'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      const _PermissionPreview(),
    ],
  );

  Widget _devices(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _SectionHeading(
        title: 'Authorised devices',
        subtitle: 'Each device will have its own identity and protected encryption keys.',
      ),
      const SizedBox(height: 10),
      const _MemberTile(
        initials: 'PH',
        name: 'This phone',
        detail: 'Current device · Local database',
        role: 'CURRENT',
      ),
      const SizedBox(height: 8),
      _MemberTile(
        initials: '＋',
        name: 'Add another device',
        detail: 'Link a second phone after secure device verification is implemented.',
        role: 'PLANNED',
        onTap: () => _showPlanned('Add another device'),
      ),
      const SizedBox(height: 12),
      _StatusPanel(
        icon: Icons.key_rounded,
        title: 'Device key protection',
        description: 'Device-specific private keys and family workspace key exchange are not implemented in this prototype.',
        label: 'DESIGN REQUIRED',
        color: Color(0xFF9A6A16),
        actionLabel: 'View security approach',
        onAction: () => _showPlanned('Device identity and key exchange'),
      ),
    ],
  );
}

class _PrototypeNotice extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: const Color(0xFFEAF4F5),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFD6E9EB)),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.shield_outlined, color: Color(0xFF087F8C), size: 25),
        SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Your data. Your devices. Your choice.', style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF172B4D))),
              SizedBox(height: 4),
              Text(
                'This screen shows the planned experience. No family data is being shared and no cloud service is connected.',
                style: TextStyle(fontSize: 12, height: 1.4, color: Color(0xFF526579)),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF172B4D))),
      const SizedBox(height: 3),
      Text(subtitle, style: const TextStyle(fontSize: 12, color: Color(0xFF758398), height: 1.35)),
    ],
  );
}

class _WorkspaceCard extends StatelessWidget {
  const _WorkspaceCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.status,
    required this.active,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String description;
  final String status;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: active ? const Color(0xFF087F8C) : const Color(0xFFE7EDF2), width: active ? 1.5 : 1),
        ),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: active ? const Color(0xFFE6F3F4) : const Color(0xFFF1F4F7),
              child: Icon(icon, color: active ? const Color(0xFF087F8C) : const Color(0xFF758398)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF172B4D))),
                  const SizedBox(height: 3),
                  Text(description, style: const TextStyle(fontSize: 11, color: Color(0xFF758398))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(status, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: active ? const Color(0xFF16845B) : const Color(0xFF9A6A16))),
                if (active) const Icon(Icons.check_circle_rounded, color: Color(0xFF16845B), size: 18),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.icon,
    required this.title,
    required this.description,
    required this.label,
    required this.color,
    this.actionLabel,
    this.onAction,
  });
  final IconData icon;
  final String title;
  final String description;
  final String label;
  final Color color;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFE7EDF2)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Icon(icon, color: const Color(0xFF087F8C), size: 22),
          const SizedBox(width: 9),
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF172B4D)))),
          Text(label, style: TextStyle(fontSize: 9, letterSpacing: .4, fontWeight: FontWeight.w900, color: color)),
        ]),
        const SizedBox(height: 8),
        Text(description, style: const TextStyle(color: Color(0xFF758398), fontSize: 12, height: 1.4)),
        if (actionLabel != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ),
        ],
      ],
    ),
  );
}

class _PermissionPreview extends StatelessWidget {
  const _PermissionPreview();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFE7EDF2)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Planned family permissions', style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF172B4D))),
        const SizedBox(height: 6),
        const Text(
          'Workspace-level roles',
          style: TextStyle(fontSize: 11, color: Color(0xFF758398)),
        ),
        const SizedBox(height: 8),
        for (final role in const [
          ('OWNER', 'Full control, including workspace ownership and member access.'),
          ('ADMIN', 'Manage members and settings; cannot transfer ownership.'),
          ('MEMBER', 'Read and write records allowed by account visibility.'),
          ('READ_ONLY', 'View permitted shared records without changing them.'),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 82,
                  child: Text(
                    role.$1,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF087F8C),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    role.$2,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      color: Color(0xFF526579),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const Divider(height: 20),
        const Text(
          'Planned permission controls',
          style: TextStyle(fontSize: 11, color: Color(0xFF758398)),
        ),
        const SizedBox(height: 8),
        for (final item in const [
          ('View shared records', Icons.visibility_outlined),
          ('Add transactions', Icons.add_circle_outline),
          ('Edit permitted records', Icons.edit_outlined),
          ('Manage members', Icons.manage_accounts_outlined),
          ('Remove access and rotate keys', Icons.key_off_outlined),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(item.$2, size: 17, color: const Color(0xFF087F8C)),
              const SizedBox(width: 9),
              Expanded(child: Text(item.$1, style: const TextStyle(fontSize: 12, color: Color(0xFF526579)))),
              const Text('PLANNED', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF9A6A16))),
            ]),
          ),
      ],
    ),
  );
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.initials,
    required this.name,
    required this.detail,
    required this.role,
    this.onTap,
  });
  final String initials;
  final String name;
  final String detail;
  final String role;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: const Color(0xFFEAF3F4),
        child: Text(initials, style: const TextStyle(color: Color(0xFF087F8C), fontWeight: FontWeight.w800)),
      ),
      title: Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(detail, style: const TextStyle(fontSize: 11)),
      trailing: Text(role, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFF087F8C))),
    ),
  );
}

class _RoadmapItem extends StatelessWidget {
  const _RoadmapItem({
    required this.number,
    required this.title,
    required this.detail,
    required this.state,
  });
  final String number;
  final String title;
  final String detail;
  final String state;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0xFFE7EDF2)),
      ),
      child: Row(children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: const Color(0xFFEAF3F4), borderRadius: BorderRadius.circular(11)),
          child: Text(number, style: const TextStyle(color: Color(0xFF087F8C), fontWeight: FontWeight.w900, fontSize: 11)),
        ),
        const SizedBox(width: 11),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF172B4D))),
            const SizedBox(height: 2),
            Text(detail, style: const TextStyle(fontSize: 11, color: Color(0xFF758398))),
          ],
        )),
        const SizedBox(width: 5),
        Text(state, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFF9A6A16))),
      ]),
    ),
  );
}
