import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../due.dart';
import '../entry.dart';
import '../matching.dart';
import '../sms.dart';
import '../store.dart';

/// Turns bank messages into records after the user confirms them.
class SmsScreen extends StatefulWidget {
  const SmsScreen({super.key, required this.store});

  final Store store;

  @override
  State<SmsScreen> createState() => _SmsScreenState();
}

class _SmsScreenState extends State<SmsScreen> {
  static const _channel = MethodChannel('finance/sms');

  List<Sms> _unread = [];
  List<Map<String, Object?>> _promotions = [];
  List<Payment> _payments = [];
  List<LiabilityPayment> _liabilityPayments = [];
  List<Map<String, Object?>> _liabilityAccounts = [];
  List<Entry> _existing = [];
  List<Link> _links = [];
  String _status = 'Choose a period, then tap Read SMS.';
  bool _busy = false;
  int _sinceMillis = 0;
  int? _untilExclusiveMillis;
  String _rangeLabel = 'All available';

  @override
  void initState() {
    super.initState();
    _setPreset('90');
  }

  Future<void> _chooseCustomRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1),
      initialDateRange: DateTimeRange(
        start: DateTime.fromMillisecondsSinceEpoch(_sinceMillis == 0
            ? now.subtract(const Duration(days: 30)).millisecondsSinceEpoch
            : _sinceMillis),
        end: now,
      ),
    );
    if (range == null || !mounted) return;
    setState(() {
      _sinceMillis = DateTime(range.start.year, range.start.month, range.start.day)
          .millisecondsSinceEpoch;
      _untilExclusiveMillis = DateTime(range.end.year, range.end.month, range.end.day + 1)
          .millisecondsSinceEpoch;
      _rangeLabel = '${formatDate(range.start)} to ${formatDate(range.end)}';
    });
  }

  void _setPreset(String value) {
    final now = DateTime.now();
    setState(() {
      switch (value) {
        case 'all':
          _sinceMillis = 0;
          _untilExclusiveMillis = DateTime(now.year, now.month, now.day + 1)
              .millisecondsSinceEpoch;
          _rangeLabel = 'All available';
          break;
        case '7':
        case '30':
        case '90':
          final days = int.parse(value);
          final start = now.subtract(Duration(days: days));
          _sinceMillis = DateTime(start.year, start.month, start.day).millisecondsSinceEpoch;
          _untilExclusiveMillis = DateTime(now.year, now.month, now.day + 1)
              .millisecondsSinceEpoch;
          _rangeLabel = 'Last $days days';
          break;
      }
    });
  }

  Future<void> _read() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'Reading messages…';
      _payments = [];
      _liabilityPayments = [];
      _unread = [];
      _promotions = [];
      _existing = [];
    });
    try {
      final raw = await _channel.invokeListMethod<Map>(
        'read',
        {
          'since': _sinceMillis,
          'until': _untilExclusiveMillis ?? DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch,
        },
      );
      final known = await widget.store.allIds();
      final existing = await widget.store.all();
      final links = await widget.store.links();
      final liabilityAccounts = await widget.store.financialAccounts();
      final pendingRows = await widget.store.pendingSmsMessages();
      final messages = <Map>[];
      final pendingIndexes = <String, int>{};
      for (final row in pendingRows) {
        final timestamp = row['received_at'] as int;
        if (timestamp < _sinceMillis ||
            (_untilExclusiveMillis != null && timestamp >= _untilExclusiveMillis!)) {
          continue;
        }
        final sender = row['sender'] as String;
        final key = '$sender|$timestamp';
        pendingIndexes[key] = messages.length;
        messages.add({
          'sender': sender,
          'body': row['body'],
          'date': timestamp,
          '_pendingId': row['id'],
        });
      }
      for (final item in raw ?? <Map>[]) {
        final sender = item['sender'];
        final body = item['body'];
        final timestamp = item['date'];
        if (sender is! String || body is! String || timestamp is! num) continue;
        final key = '$sender|${timestamp.toInt()}';
        final pendingIndex = pendingIndexes[key];
        if (pendingIndex != null) {
          // Prefer the original inbox body for stable legacy transaction IDs;
          // carry the worker queue ID so the masked background copy is resolved.
          messages[pendingIndex] = {...item, '_pendingId': messages[pendingIndex]['_pendingId']};
        } else {
          messages.add(item);
        }
      }
      final payments = <Payment>[];
      final liabilityPayments = <LiabilityPayment>[];
      final dues = <String, Due>{};
      final unread = <Sms>[];
      final discoveredSenders = <String>{};
      final completedPendingIds = <String>[];
      final decisions = <SmsDecision>[];
      // Newest first, so the first bill seen for a title is the current one.
      for (final m in messages) {
        final sender = m['sender'];
        final body = m['body'];
        final timestamp = m['date'];
        if (sender is! String || body is! String || timestamp is! num) continue;
        final sms = Sms(
          sender,
          body,
          DateTime.fromMillisecondsSinceEpoch(timestamp.toInt()),
          sourceId: m['_pendingId'] as String?,
        );
        if (sms.date.isAfter(DateTime.now().add(const Duration(days: 1)))) continue;
        var kind = classifySms(sms);
        final fingerprint = smsTemplateFingerprint(sms);
        if (kind == SmsKind.security) {
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'excluded', reason: 'Security / OTP protection',
            occurredAt: sms.date.millisecondsSinceEpoch));
          if (sms.sourceId != null) completedPendingIds.add(sms.sourceId!);
          continue;
        }
        if (kind == SmsKind.unknown) {
          final learnedKind = await widget.store.approvedSmsTemplateKind(sms.sender, fingerprint);
          if (learnedKind != null) {
            kind = SmsKind.values.firstWhere((item) => item.name == learnedKind,
                orElse: () => SmsKind.unknown);
          }
        }
        if (kind != SmsKind.promotion && !isMoneyMessage(sms.sender, sms.body)) {
          if (sms.sourceId != null) completedPendingIds.add(sms.sourceId!);
          continue;
        }
        discoveredSenders.add(sms.sender);
        final sourceStatus = await widget.store.smsSourceStatus(sms.sender);
        if (sourceStatus == 'blocked' || sourceStatus == 'paused') {
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'ignored', reason: 'Sender is $sourceStatus',
            occurredAt: sms.date.millisecondsSinceEpoch));
          if (sms.sourceId != null) completedPendingIds.add(sms.sourceId!);
          continue;
        }
        if (kind == SmsKind.promotion) {
          await widget.store.saveSmsOffer(sender: sms.sender, fingerprint: fingerprint,
            receivedAt: sms.date.millisecondsSinceEpoch, maskedBody: mask(sms.body));
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'saved_offer', reason: 'Stored separately from transactions',
            occurredAt: sms.date.millisecondsSinceEpoch));
          if (sms.sourceId != null) completedPendingIds.add(sms.sourceId!);
          continue;
        }
        final action = await widget.store.smsSourceRule(sms.sender, kind.name);
        if (action == 'ignore') {
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'ignored', reason: 'Sender message-type rule',
            occurredAt: sms.date.millisecondsSinceEpoch));
          if (sms.sourceId != null) completedPendingIds.add(sms.sourceId!);
          continue;
        }
        if (action == 'review') {
          unread.add(sms);
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'review', reason: 'Sender message-type rule',
            occurredAt: sms.date.millisecondsSinceEpoch));
          continue;
        }
        final liabilityPayment = readLiabilityPayment(sms, classifiedKind: kind);
        if (liabilityPayment != null) {
          if (await widget.store.hasLiabilityPayment(liabilityPayment.fingerprint)) {
            if (sms.sourceId != null) completedPendingIds.add(sms.sourceId!);
            decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
              kind: kind.name, decision: 'duplicate_liability_payment',
              reason: 'This repayment was already matched to a liability',
              occurredAt: sms.date.millisecondsSinceEpoch));
            continue;
          }
          liabilityPayments.add(liabilityPayment);
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'awaiting_liability_match',
            reason: 'Detected repayment; user must match the correct liability',
            occurredAt: sms.date.millisecondsSinceEpoch));
          continue;
        }
        final payment = readPayment(sms);
        final due = readDue(sms);
        if (payment != null) {
          if (!known.contains(payment.id)) {
            payments.add(payment);
          } else if (sms.sourceId != null) {
            completedPendingIds.add(sms.sourceId!);
          }
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'awaiting_confirmation', reason: 'Recognised parser; user confirmation required',
            occurredAt: sms.date.millisecondsSinceEpoch));
        } else if (due != null) {
          dues.putIfAbsent(due.title, () => due);
          if (sms.sourceId != null) completedPendingIds.add(sms.sourceId!);
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'bill_refreshed', reason: 'Recognised bill notice',
            occurredAt: sms.date.millisecondsSinceEpoch));
        } else {
          unread.add(sms);
          decisions.add(SmsDecision(sender: sms.sender, fingerprint: fingerprint,
            kind: kind.name, decision: 'review', reason: 'No matching parser',
            occurredAt: sms.date.millisecondsSinceEpoch));
        }
      }
      await widget.store.recordSmsDecisions(decisions);
      await widget.store.discoverSmsSources(discoveredSenders);
      await widget.store.completePendingSms(completedPendingIds);
      final savedOffers = await widget.store.smsOffers();
      for (final due in dues.values) {
        await widget.store.addDueIfNew(due);
      }
      if (!mounted) return;
      setState(() {
        _payments = payments;
        _liabilityPayments = liabilityPayments;
        _liabilityAccounts = liabilityAccounts;
        _unread = unread;
        _promotions = savedOffers;
        _existing = existing;
        _links = links;
        _status = '${payments.length} new purchases and utility payments to check. '
            '${liabilityPayments.length} loan/card repayments detected for liability matching. '
            'Bills found are under Bills & due dates.'
            '${(raw?.length ?? 0) >= 3000 ? ' Only the newest 3000 messages were read. Choose a shorter period for older ones.' : ''}';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _status = e.code == 'denied'
          ? 'Permission not given. Open phone Settings, Apps, finance_app, '
              'Permissions, SMS, Allow.'
          : 'Could not read the selected SMS messages.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _status = 'Could not process the selected SMS messages.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }


  Future<void> _approveTemplate(Sms sms) async {
    var selected = SmsKind.purchase;
    final kind = await showDialog<SmsKind>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: const Text('Approve message template'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('This remembers what kind of message this layout is. Every transaction still needs your confirmation.'),
            const SizedBox(height: 12),
            DropdownButton<SmsKind>(
              value: selected,
              isExpanded: true,
              items: const [
                DropdownMenuItem(value: SmsKind.purchase, child: Text('Card purchase')),
                DropdownMenuItem(value: SmsKind.billPayment, child: Text('Utility payment')),
                DropdownMenuItem(value: SmsKind.incomingTransfer, child: Text('Money received')),
                DropdownMenuItem(value: SmsKind.outgoingTransfer, child: Text('Transfer sent')),
                DropdownMenuItem(value: SmsKind.refundOrReversal, child: Text('Refund / reversal')),
                DropdownMenuItem(value: SmsKind.cardRepayment, child: Text('Card repayment')),
                DropdownMenuItem(value: SmsKind.loanRepayment, child: Text('Loan / lease repayment')),
                DropdownMenuItem(value: SmsKind.billNotice, child: Text('Bill notice')),
              ],
              onChanged: (value) {
                if (value != null) refresh(() => selected = value);
              },
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, selected), child: const Text('Approve template')),
          ],
        ),
      ),
    );
    if (kind == null || !mounted) return;
    await widget.store.approveSmsTemplate(
      sender: sms.sender,
      fingerprint: smsTemplateFingerprint(sms),
      kind: kind.name,
      maskedSample: mask(sms.body),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved. Read SMS again to use it.')),
    );
  }

  Future<void> _showAuditHistory() async {
    final history = await widget.store.smsAuditHistory(limit: 100);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * .75,
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('SMS decision history', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text('Stores sender, template fingerprint and decision reason only. Raw SMS bodies are not recorded in this history.'),
            ),
            const Divider(),
            Expanded(
              child: history.isEmpty
                ? const Center(child: Text('No SMS decisions recorded yet.'))
                : ListView.builder(
                    itemCount: history.length,
                    itemBuilder: (context, index) {
                      final item = history[index];
                      final date = DateTime.fromMillisecondsSinceEpoch(item['occurred_at'] as int);
                      return ListTile(
                        title: Text('${item['sender_key']} · ${item['decision']}'),
                        subtitle: Text('${item['message_kind']} · ${item['reason']}\n${date.toIso8601String()}'),
                      );
                    },
                  ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _manageSources() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, refreshSheet) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(context).size.height * .78,
            child: FutureBuilder<List<Map<String, Object?>>>(
              future: widget.store.smsSources(),
              builder: (context, snapshot) {
                final sources = snapshot.data ?? [];
                return Column(children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('SMS source management', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                      SizedBox(height: 5),
                      Text('Recognised purchases and bills are shown for you to confirm. Block or pause a sender to skip it. Set a message type to Review or Ignore to change that. Nothing is added by itself.'),
                    ]),
                  ),
                  const Divider(height: 1),
                  TextButton.icon(
                    onPressed: () async {
                      final controller = TextEditingController();
                      final sender = await showDialog<String>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('Add SMS sender'),
                          content: TextField(controller: controller, autofocus: true, decoration: const InputDecoration(labelText: 'Sender ID or name')),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
                            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Add')),
                          ],
                        ),
                      );
                      if (sender != null && sender.isNotEmpty) {
                        await widget.store.discoverSmsSources([sender]);
                        refreshSheet(() {});
                      }
                    },
                    icon: const Icon(Icons.add),
                    label: const Text('Add sender'),
                  ),
                  Expanded(child: sources.isEmpty
                    ? const Center(child: Text('No senders discovered yet. Read SMS first.'))
                    : ListView(children: [
                      for (final source in sources)
                        ExpansionTile(
                          key: ValueKey(source['sender_key']),
                          title: Text(source['display_name'] as String),
                          subtitle: Text('Status: ${source['status']}'),
                          trailing: PopupMenuButton<String>(
                            onSelected: (value) async {
                              if (value == 'remove') {
                                await widget.store.removeSmsSource(source['display_name'] as String);
                              } else {
                                await widget.store.setSmsSourceStatus(source['display_name'] as String, value);
                              }
                              refreshSheet(() {});
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'approved', child: Text('Approve sender')),
                              PopupMenuItem(value: 'pending', child: Text('Disapprove / pending')),
                              PopupMenuItem(value: 'paused', child: Text('Pause sender')),
                              PopupMenuItem(value: 'blocked', child: Text('Block sender')),
                              PopupMenuItem(value: 'remove', child: Text('Remove configuration')),
                            ],
                          ),
                          children: [
                            FutureBuilder<Map<String, String>>(
                              future: widget.store.smsSourceRules(source['display_name'] as String),
                              builder: (context, rulesSnapshot) {
                                final rules = rulesSnapshot.data ?? <String, String>{};
                                const kinds = [
                                  ('purchase', 'Card purchases'),
                                  ('billPayment', 'Utility payments'),
                                  ('incomingTransfer', 'Money received'),
                                  ('outgoingTransfer', 'Transfers sent'),
                                  ('refundOrReversal', 'Refunds / reversals'),
                                  ('cardRepayment', 'Card repayments'),
                                  ('loanRepayment', 'Loan / lease repayments'),
                                  ('billNotice', 'Bill and due notices'),
                                  ('unknown', 'Unrecognised messages'),
                                ];
                                return Column(children: [
                                  for (final item in kinds)
                                    ListTile(
                                      dense: true,
                                      title: Text(item.$2),
                                      trailing: SizedBox(
                                        width: 142,
                                        child: DropdownButton<String>(
                                          isExpanded: true,
                                          value: rules[item.$1] ?? widget.store.defaultSmsAction(item.$1),
                                          items: const [
                                            DropdownMenuItem(value: 'allow', child: Text('Allow parser')),
                                            DropdownMenuItem(value: 'review', child: Text('Review')),
                                            DropdownMenuItem(value: 'ignore', child: Text('Ignore')),
                                          ],
                                          onChanged: rulesSnapshot.connectionState == ConnectionState.done
                                              ? (value) async {
                                                  if (value == null) return;
                                                  await widget.store.setSmsSourceRule(source['display_name'] as String, item.$1, value);
                                                  refreshSheet(() {});
                                                }
                                              : null,
                                        ),
                                      ),
                                    ),
                                  const Padding(
                                    padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                                    child: Text('Security / OTP messages are always excluded. Promotions are kept separately for offers intelligence and are never converted into transactions.', style: TextStyle(fontSize: 12)),
                                  ),
                                ]);
                              },
                            ),
                          ],
                        ),
                    ]),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Removing a sender does not delete imported transactions. Promotional messages are shown separately and never create transactions. A sender you explicitly block will not be processed.', style: TextStyle(fontSize: 12)),
                  ),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }

  bool _looksRepeated(Payment p) =>
      looksRepeated(p.amountCents, p.sms.date, p.shop, _existing) ||
      fromStatement(_links, p.amountCents, p.sms.date);

  Future<void> _matchLiabilityPayment(LiabilityPayment payment) async {
    final matchingAccounts = _liabilityAccounts.where((account) {
      final type = account['account_type'];
      return payment.kind == SmsKind.cardRepayment
          ? type == 'creditCard'
          : type == 'loan' || type == 'lease';
    }).toList();

    if (matchingAccounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(payment.kind == SmsKind.cardRepayment
            ? 'Add the credit card account before matching this repayment.'
            : 'Add the loan or lease account before matching this repayment.'),
      ));
      return;
    }

    String? selectedAccountId = matchingAccounts.first['id'] as String;
    final principalController = TextEditingController();
    final interestController = TextEditingController();
    String? validationMessage;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Match repayment to liability'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Detected payment: LKR ${formatCents(payment.amountCents)}'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedAccountId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Card, loan or lease'),
                  items: [
                    for (final account in matchingAccounts)
                      DropdownMenuItem(
                        value: account['id'] as String,
                        child: Text(
                          '${account['name']} · LKR ${formatCents(account['outstanding_cents'] as int)} outstanding',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => updateDialog(() {
                    selectedAccountId = value;
                    validationMessage = null;
                  }),
                ),
                if (payment.kind == SmsKind.loanRepayment) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Use your loan statement to split the payment. Principal reduces the loan balance; interest is recorded as an expense. Do not guess.',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: principalController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Principal paid (LKR)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: interestController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Interest paid (LKR)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ] else
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(
                      'The full payment reduces the credit-card liability. It is not recorded as a second expense.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                if (validationMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    validationMessage!,
                    style: TextStyle(color: Theme.of(dialogContext).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (selectedAccountId == null) {
                  updateDialog(() => validationMessage = 'Select an account.');
                  return;
                }
                if (payment.kind == SmsKind.loanRepayment) {
                  final principal = parseCents(principalController.text);
                  final interest = parseCents(interestController.text);
                  if (principal == null || interest == null ||
                      principal < 0 || interest < 0 ||
                      principal + interest != payment.amountCents) {
                    updateDialog(() => validationMessage =
                        'Principal and interest must add up to the detected payment exactly.');
                    return;
                  }
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Confirm and update'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || selectedAccountId == null) {
      principalController.dispose();
      interestController.dispose();
      return;
    }

    final principal = payment.kind == SmsKind.cardRepayment
        ? payment.amountCents
        : parseCents(principalController.text)!;
    final interest = payment.kind == SmsKind.cardRepayment
        ? 0
        : parseCents(interestController.text)!;
    principalController.dispose();
    interestController.dispose();

    setState(() => _busy = true);
    try {
      await widget.store.recordLiabilityPayment(
        id: payment.id,
        accountId: selectedAccountId!,
        sourceFingerprint: payment.fingerprint,
        paymentKind: payment.kind.name,
        amountCents: payment.amountCents,
        principalCents: principal,
        interestCents: interest,
        occurredOn: formatDate(payment.sms.date),
      );
      if (payment.sms.sourceId != null) {
        await widget.store.completePendingSms([payment.sms.sourceId!]);
      }
      if (!mounted) return;
      setState(() {
        _liabilityPayments.removeWhere((item) => item.fingerprint == payment.fingerprint);
        _busy = false;
        _status = payment.kind == SmsKind.cardRepayment
            ? 'Credit-card repayment matched. The card balance was reduced without adding a second expense.'
            : 'Loan repayment matched. Principal reduced the loan balance and interest was recorded as an expense.';
      });
      final accounts = await widget.store.financialAccounts();
      if (mounted) setState(() => _liabilityAccounts = accounts);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Repayment was not saved: ${error.toString()}'),
      ));
    }
  }

  Future<void> _add(List<Payment> chosen) async {
    if (_busy) return;
    final unique = <String, Payment>{for (final payment in chosen) payment.id: payment};
    final adding = unique.values.toList();
    if (adding.isEmpty) return;
    setState(() => _busy = true);
    try {
      // One database transaction: either the selected batch is saved, or none
      // of it is. Re-running the same import safely ignores existing IDs.
      final added = await widget.store.saveNewEntries(
        adding.map((payment) => payment.toEntry()).toList(),
      );
      final latest = await widget.store.all();
      await widget.store.completePendingSms(
        adding.map((payment) => payment.sms.sourceId).whereType<String>(),
      );
      if (!mounted) return;
      setState(() {
        _existing = latest;
        _payments.removeWhere((payment) => unique.containsKey(payment.id));
        _status = 'Added $added. ${_payments.length} left to check.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _status = 'No records from this batch were saved. Please retry.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyUnread() async {
    try {
      final text = samples(_unread)
          .map((m) => '${m.sender} | ${mask(m.body)}')
          .join('\n\n');
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied. Remove names and addresses before sharing.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not copy the selected message samples.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fresh = _payments.where((p) => !_looksRepeated(p)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('From SMS'),
        actions: [
          IconButton(tooltip: 'SMS decision history', icon: const Icon(Icons.history), onPressed: _showAuditHistory),
          IconButton(tooltip: 'Manage SMS sources', icon: const Icon(Icons.tune_rounded), onPressed: _manageSources),
          PopupMenuButton<String>(
            tooltip: 'Choose SMS date range',
            onSelected: (value) {
              if (value == 'custom') {
                _chooseCustomRange();
              } else {
                _setPreset(value);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'all', child: Text('All available messages')),
              PopupMenuItem(value: '7', child: Text('Last 7 days')),
              PopupMenuItem(value: '30', child: Text('Last 30 days')),
              PopupMenuItem(value: '90', child: Text('Last 90 days')),
              PopupMenuItem(value: 'custom', child: Text('Custom date range…')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FutureBuilder<List<Map<String, Object?>>>(
            future: widget.store.pendingSmsMessages(),
            builder: (context, snapshot) {
              final count = snapshot.data?.length ?? 0;
              if (count == 0) return const SizedBox.shrink();
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.schedule_rounded),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '$count masked messages captured by the weekly background scan are waiting for review.',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Text('Import period: $_rangeLabel', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Text(_status),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _read,
            child: Text(_busy ? 'Please wait…' : 'Read SMS'),
          ),
          const SizedBox(height: 6),
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.pause_circle_outline),
            title: Text('Weekly background scan unavailable'),
            subtitle: Text(
              'Disabled for security until encrypted staging is implemented. '
              'Use Read SMS to scan manually; messages are reviewed before anything is saved.',
            ),
          ),
          if (_liabilityPayments.isNotEmpty) ...[
            _heading('Loan and card repayments detected (${_liabilityPayments.length})'),
            const Text('Match each detected repayment to the correct account. Card payments reduce the card balance; loan payments require a confirmed principal/interest split.', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
            for (final p in _liabilityPayments)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: Text('LKR ${formatCents(p.amountCents)}'),
                subtitle: Text('${smsKindLabel(p.kind)} · ${formatDate(p.sms.date)} · ${p.sms.sender}'),
                trailing: FilledButton.tonal(
                  onPressed: _busy ? null : () => _matchLiabilityPayment(p),
                  child: const Text('Match'),
                ),
              ),
          ],
          if (_payments.isNotEmpty) _heading('Payments found'),
          if (fresh.isNotEmpty)
            OutlinedButton(
              onPressed: _busy ? null : () => _add(fresh),
              child: Text('Add all ${fresh.length}'),
            ),
          for (final p in _payments)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('LKR ${formatCents(p.amountCents)}  ·  ${p.shop}'),
              subtitle: Text([
                formatDate(p.sms.date),
                p.category,
                if (_looksRepeated(p)) 'CHECK: same amount already recorded',
              ].join('  ·  ')),
              trailing: IconButton(
                tooltip: 'Add',
                icon: const Icon(Icons.add_circle),
                onPressed: _busy ? null : () => _add([p]),
              ),
            ),
          if (_promotions.isNotEmpty) ...[
            _heading('Offers & promotions (${_promotions.length})'),
            const Text('These messages are kept separate from your transaction ledger. Review offers that may reduce the cost of products or services you normally buy.', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
            for (final offer in _promotions.take(30))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.local_offer_outlined),
                title: Text('${offer['sender_key']} · ${DateTime.fromMillisecondsSinceEpoch(offer['received_at'] as int).toIso8601String().substring(0, 10)}'),
                subtitle: Text(offer['masked_body'] as String, maxLines: 3, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: 'Dismiss offer',
                  icon: const Icon(Icons.close),
                  onPressed: () async {
                    await widget.store.dismissSmsOffer(offer['id'] as String);
                    final latest = await widget.store.smsOffers();
                    if (mounted) setState(() => _promotions = latest);
                  },
                ),
              ),
          ],
          if (_unread.isNotEmpty) ...[
            _heading('Not understood yet (${_unread.length})'),
            OutlinedButton(onPressed: _copyUnread, child: const Text('Copy samples')),
            for (final m in _unread.take(50))
              ListTile(
                contentPadding: EdgeInsets.zero,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Approve this message template',
                      icon: const Icon(Icons.rule_folder_outlined),
                      onPressed: () => _approveTemplate(m),
                    ),
                    if (m.sourceId != null)
                      IconButton(
                        tooltip: 'Dismiss review item',
                        icon: const Icon(Icons.close),
                        onPressed: () async {
                          await widget.store.completePendingSms([m.sourceId!]);
                          if (mounted) setState(() => _unread.remove(m));
                        },
                      ),
                  ],
                ),
                title: Text('${m.sender}  ·  ${formatDate(m.date)}'),
                subtitle: Text(
                  '${smsKindLabel(classifySms(m))}\\n${mask(m.body)}',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );
}
