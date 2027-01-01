import 'package:flutter/material.dart';

import '../design.dart';

import '../../records/models/entry.dart';
import '../../advisor/insights/insights.dart';
import '../store.dart';
import '../../inbox/screens/email_screen.dart';
import '../../inbox/screens/sms_screen.dart';

class AdvisorScreen extends StatelessWidget {
  const AdvisorScreen({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Financial insights')),
        body: FutureBuilder<List<Entry>>(
          future: store.all(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Could not load your records: ${snapshot.error}'));
            }
            final entries = snapshot.data ?? [];
            var income = 0;
            var expenses = 0;
            for (final entry in entries) {
              if (entry.isIncome) {
                income += entry.amountCents;
              } else {
                expenses += entry.amountCents;
              }
            }
            final net = income - expenses;
            final rate = income == 0 ? null : ((net / income) * 100);
            final message = entries.isEmpty
                ? 'Add income and expense records to start receiving useful financial observations.'
                : income == 0
                    ? 'You have recorded expenses but no income yet. Add your income records before using savings-rate analysis.'
                    : net < 0
                        ? 'Recorded expenses are higher than recorded income. Review your largest spending categories and upcoming bills.'
                        : 'Your recorded income is currently higher than expenses. Protect this surplus by planning upcoming bills and savings.';
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _ModuleHero(
                  icon: Icons.auto_awesome_rounded,
                  title: 'Make better money decisions',
                  subtitle: 'A single place for spending patterns, risks and practical next steps.',
                  color: Color(0xFF7655A6),
                ),
                const SizedBox(height: 16),
                const _StatusCard(
                  title: 'AI connection',
                  status: 'Not connected',
                  detail: 'This screen currently uses basic calculations only. No AI service is connected and no AI-generated advice is being presented.',
                  icon: Icons.lock_outline_rounded,
                ),
                const SizedBox(height: 16),
                const Text('Starter financial snapshot', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _NumberCard(label: 'Income recorded', value: 'LKR ${formatCents(income)}', icon: Icons.south_west_rounded)),
                  const SizedBox(width: 10),
                  Expanded(child: _NumberCard(label: 'Expenses recorded', value: 'LKR ${formatCents(expenses)}', icon: Icons.north_east_rounded)),
                ]),
                const SizedBox(height: 10),
                _NumberCard(
                  label: 'Recorded net cash flow',
                  value: 'LKR ${formatCents(net)}',
                  icon: Icons.account_balance_wallet_outlined,
                  valueColor: net < 0 ? spendToneFor(context) : incomeToneFor(context),
                  footnote: rate == null ? 'Savings rate unavailable until income is recorded.' : 'Simple recorded savings rate: ${rate.toStringAsFixed(1)}%',
                ),
                const SizedBox(height: 16),
                const Text('Current observation', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                _StatusCard(title: 'Basic analysis', status: 'Based on saved records', detail: message, icon: Icons.lightbulb_outline_rounded),
                const SizedBox(height: 12),
                const Text('Things to check', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                FutureBuilder<List<Map<String, Object?>>>(
                  future: store.smsOffers(),
                  builder: (context, offers) {
                    final found = insights(
                      entries,
                      [for (final o in offers.data ?? const []) '${o['masked_body']}'],
                      DateTime.now(),
                    );
                    if (found.isEmpty) {
                      return const Text('Nothing stands out yet. More months of records make this useful.');
                    }
                    return Column(children: [
                      for (final i in found)
                        _StatusCard(title: i.title, status: 'Check this', detail: i.detail, icon: Icons.search_rounded),
                    ]);
                  },
                ),
                const SizedBox(height: 12),
                const Text('Planned advisor capabilities', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const _StepTile(number: '01', title: 'Spending analysis', detail: 'Find category trends and unusual spending.'),
                const _StepTile(number: '02', title: 'Debt and bill planning', detail: 'Compare due dates, minimum payments and available cash.'),
                const _StepTile(number: '03', title: 'Personalised action plan', detail: 'Turn confirmed financial data into practical next steps.'),
              ],
            );
          },
        ),
      );
}

class FreedomScreen extends StatelessWidget {
  const FreedomScreen({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Financial freedom')),
        body: FutureBuilder<List<Entry>>(
          future: store.all(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Could not load your records: ${snapshot.error}'));
            }
            final entries = snapshot.data ?? [];
            var income = 0;
            var expenses = 0;
            for (final entry in entries) {
              if (entry.isIncome) {
                income += entry.amountCents;
              } else {
                expenses += entry.amountCents;
              }
            }
            final net = income - expenses;
            final rate = income == 0 ? null : (net / income) * 100;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _ModuleHero(
                  icon: Icons.flag_rounded,
                  title: 'Track progress towards freedom',
                  subtitle: 'Measure the habits and milestones that move you towards financial independence.',
                  color: Color(0xFF21815E),
                ),
                const SizedBox(height: 16),
                const Text('Your current indicators', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                _NumberCard(label: 'Recorded net cash flow', value: 'LKR ${formatCents(net)}', icon: Icons.account_balance_wallet_outlined, valueColor: net < 0 ? spendToneFor(context) : incomeToneFor(context)),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _NumberCard(label: 'Income recorded', value: 'LKR ${formatCents(income)}', icon: Icons.trending_up_rounded)),
                  const SizedBox(width: 10),
                  Expanded(child: _NumberCard(label: 'Expenses recorded', value: 'LKR ${formatCents(expenses)}', icon: Icons.trending_down_rounded)),
                ]),
                const SizedBox(height: 10),
                _NumberCard(label: 'Simple savings rate', value: rate == null ? 'Not available' : '${rate.toStringAsFixed(1)}%', icon: Icons.savings_outlined, footnote: 'Calculated from all saved income and expense records, not a verified bank balance.'),
                const SizedBox(height: 18),
                const Text('Goals to set up', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                const _GoalTile(icon: Icons.emergency_outlined, title: 'Emergency fund', detail: 'Set a target based on essential monthly expenses.', status: 'Set it under More, Freedom goals'),
                const _GoalTile(icon: Icons.credit_card_off_rounded, title: 'Debt reduction', detail: 'Track outstanding loans, leases and card balances.', status: 'Record them under More, Credit cards, loans and leases'),
                const _GoalTile(icon: Icons.account_balance_outlined, title: 'Net worth', detail: 'Combine verified assets and liabilities.', status: 'Enter your savings under More, Freedom goals'),
                const _GoalTile(icon: Icons.flag_outlined, title: 'Financial independence target', detail: 'Define a target and estimate progress over time.', status: 'Set it under More, Freedom goals'),
                const SizedBox(height: 14),
                Text('Important: net cash flow is not net worth. This app does not yet collect all your assets, account balances or outstanding liabilities, so it cannot calculate your true net worth or financial-independence date.', style: TextStyle(color: mutedToneFor(context), height: 1.45, fontSize: 12)),
              ],
            );
          },
        ),
      );
}

class _ModuleHero extends StatelessWidget {
  const _ModuleHero({required this.icon, required this.title, required this.subtitle, required this.color});
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [color, color.withOpacity(.78)], begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(children: [
          Container(width: 52, height: 52, decoration: BoxDecoration(color: Colors.white.withOpacity(.16), borderRadius: BorderRadius.circular(16)), child: Icon(icon, color: Colors.white, size: 27)),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 5),
            Text(subtitle, style: const TextStyle(color: Colors.white, height: 1.35, fontSize: 12)),
          ])),
        ]),
      );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.title, required this.status, required this.detail, required this.icon});
  final String title;
  final String status;
  final String detail;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary, size: 23),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(status, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700, fontSize: 12)),
              const SizedBox(height: 5),
              Text(detail, style: TextStyle(color: mutedToneFor(context), height: 1.4, fontSize: 12)),
            ])),
          ]),
        ),
      );
}

class _NumberCard extends StatelessWidget {
  const _NumberCard({required this.label, required this.value, required this.icon, this.valueColor, this.footnote});
  final String label;
  final String value;
  final IconData icon;
  final Color? valueColor;
  final String? footnote;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary, size: 20),
            const SizedBox(height: 9),
            Text(label, style: TextStyle(color: mutedToneFor(context), fontSize: 11, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: valueColor ?? const Color(0xFF172B4D)), maxLines: 2, overflow: TextOverflow.ellipsis),
            if (footnote != null) ...[
              const SizedBox(height: 6),
              Text(footnote!, style: TextStyle(color: mutedToneFor(context), fontSize: 10, height: 1.35)),
            ],
          ]),
        ),
      );
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.number, required this.title, required this.detail});
  final String number;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(radius: 19, child: Text(number, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(detail),
      );
}

class _GoalTile extends StatelessWidget {
  const _GoalTile({required this.icon, required this.title, required this.detail, required this.status});
  final IconData icon;
  final String title;
  final String detail;
  final String status;

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('$detail\n$status', style: const TextStyle(height: 1.4)),
          isThreeLine: true,
        ),
      );
}

 
class MessageIntelligenceScreen extends StatelessWidget {
  const MessageIntelligenceScreen({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Email & SMS intelligence')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const _ModuleHero(
              icon: Icons.mark_email_unread_rounded,
              title: 'Turn messages into useful records',
              subtitle: 'Review transaction alerts and important financial messages without losing control of what enters your ledger.',
              color: Color(0xFF287A91),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Row(children: [
                    Icon(Icons.sms_rounded, color: Color(0xFF087F8C)),
                    SizedBox(width: 10),
                    Expanded(child: Text('SMS intelligence', style: TextStyle(fontWeight: FontWeight.w800))),
                    _SmallStatus(label: 'Available'),
                  ]),
                  const SizedBox(height: 8),
                  const Text('Read eligible financial SMS, exclude OTP messages, mask sensitive number sequences and review supported detections before saving.', style: TextStyle(color: Color(0xFF6B7C93), height: 1.4, fontSize: 12)),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SmsScreen(store: store))),
                    icon: const Icon(Icons.sync_rounded),
                    label: const Text('Open SMS import'),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Row(children: [
                    Icon(Icons.email_outlined, color: Color(0xFF087F8C)),
                    SizedBox(width: 10),
                    Expanded(child: Text('Email intelligence', style: TextStyle(fontWeight: FontWeight.w800))),
                    _SmallStatus(label: 'Available'),
                  ]),
                  const SizedBox(height: 8),
                  const Text('Import a supported local email data file or paste receipt text. Review each suggested record before saving it.', style: TextStyle(color: Color(0xFF6B7C93), height: 1.4, fontSize: 12)),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => EmailScreen(store: store))),
                    icon: const Icon(Icons.upload_file_rounded),
                    label: const Text('Open email import'),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 16),
            const Text('Your privacy controls', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            const _StepTile(number: '01', title: 'OTP exclusion', detail: 'One-time passwords must never become financial records.'),
            const _StepTile(number: '02', title: 'Sensitive data masking', detail: 'Do not retain full card or account numbers, PINs or passwords.'),
            const _StepTile(number: '03', title: 'Review before saving', detail: 'Detected messages are evidence; a confirmed transaction is stored only once.'),
            const _StepTile(number: '04', title: 'Promotions stay separate', detail: 'Promotional messages must not be mistaken for purchases or income.'),
          ],
        ),
      );
}

class _SmallStatus extends StatelessWidget {
  const _SmallStatus({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(color: const Color(0x1F087F8C), borderRadius: BorderRadius.circular(20)),
        child: Text(label, style: const TextStyle(color: Color(0xFF087F8C), fontSize: 10, fontWeight: FontWeight.w800)),
      );
}
