import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../bills/services/bills.dart';
import '../models/entry.dart';
import '../matching/matching.dart';
import '../../inbox/sms/sms.dart';
import '../../core/store.dart';

/// Adds a new record, or edits an existing one.
class EntryForm extends StatefulWidget {
  const EntryForm({super.key, required this.store, this.entry});

  final Store store;
  final Entry? entry;

  @override
  State<EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<EntryForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late final TextEditingController _note;
  late final TextEditingController _tax;
  late bool _isIncome;
  late String _category;
  late DateTime _date;
  String? _newPhoto;
  bool _saving = false;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    _isIncome = e?.isIncome ?? false;
    _category = e?.category ?? expenseCategories.first;
    _date = e == null ? DateTime.now() : DateTime.parse(e.date);
    _amount = TextEditingController(text: e == null ? '' : formatCents(e.amountCents));
    _note = TextEditingController(text: e?.note ?? '');
    _tax = TextEditingController(
      text: e == null || e.taxCents == 0 ? '' : formatCents(e.taxCents),
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _tax.dispose();
    super.dispose();
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final photo = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2000,
        imageQuality: 85,
      );
      if (photo != null && mounted) setState(() => _newPhoto = photo.path);
    } catch (error) {
      if (mounted) _showError('Could not select photo: $error');
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  /// Asks before adding a payment that is already recorded, whether it came
  /// from an SMS, a statement or was typed before.
  Future<bool> _confirmNotRepeated() async {
    final cents = parseCents(_amount.text);
    if (cents == null) return true;
    final links = await widget.store.links();
    final records = await widget.store.all();
    if (!mounted) return false;
    if (!fromStatement(links, cents, _date) &&
        !looksRepeated(cents, _date, '', records)) {
      return true;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Already recorded?'),
        content: const Text('A payment of this amount near this date is already '
            'recorded. Add it only if you paid twice.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Add anyway')),
        ],
      ),
    );
    return yes == true;
  }

  /// For a new bill photo, finds the payment that is already recorded. Returns
  /// that record to attach to, null to add a new one, or false to stop.
  Future<Object?> _billOwner() async {
    final cents = parseCents(_amount.text);
    if (cents == null) return null;
    final found = billCandidates(await widget.store.all(), cents, _date);
    if (found.isEmpty) return null;
    if (!mounted) return false;
    final answer = await showDialog<Object>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Is this bill for a recorded payment?'),
        children: [
          for (final e in found.take(5))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, e),
              child: Text('Attach to ${e.date}  •  ${e.note.isEmpty ? e.category : e.note}'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('No, it is a different payment'),
          ),
        ],
      ),
    );
    if (answer is Entry) return answer;
    return answer == true ? 'new' : false;
  }

  /// Puts the photo on a payment already recorded, so it is not counted twice.
  Future<void> _attach(Entry owner) async {
    String? bill;
    try {
      bill = await widget.store.keepBill(_newPhoto!);
      await widget.store.save(Entry(
        id: owner.id,
        isIncome: false,
        amountCents: owner.amountCents,
        category: owner.category,
        date: owner.date,
        note: owner.note.isEmpty ? _note.text.trim() : owner.note,
        taxCents: owner.taxCents,
        billFile: bill,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (bill != null) await widget.store.removeBill(bill);
      if (!mounted) return;
      setState(() => _saving = false);
      _showError('Could not attach the bill: $error');
    }
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    var checked = false;
    if (widget.entry == null && !_isIncome && _newPhoto != null) {
      final owner = await _billOwner();
      if (owner is Entry) return _attach(owner);
      if (owner == false) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      // The user has already said it is a different payment.
      checked = owner == 'new';
    }
    if (!checked && widget.entry == null && !_isIncome && !await _confirmNotRepeated()) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    String? newBill;
    final oldBill = widget.entry?.billFile ?? '';
    try {
      var bill = oldBill;
      if (_newPhoto != null) {
        newBill = await widget.store.keepBill(_newPhoto!);
        bill = newBill;
      }
      final tax = _isIncome && _tax.text.trim().isNotEmpty
          ? parseCents(_tax.text)!
          : 0;
      await widget.store.save(Entry(
        id: widget.entry?.id ?? newId(),
        isIncome: _isIncome,
        amountCents: parseCents(_amount.text)!,
        category: _category,
        date: formatDate(_date),
        note: _note.text.trim(),
        taxCents: tax,
        billFile: bill,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ));
      // The database save has committed. Old-photo cleanup is best-effort:
      // a cleanup failure must never delete the newly referenced attachment.
      if (newBill != null && oldBill.isNotEmpty) {
        try {
          await widget.store.removeBill(oldBill);
        } catch (_) {
          // An orphaned old image is safer than a broken saved record.
        }
      }
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (newBill != null) {
        try {
          await widget.store.removeBill(newBill);
        } catch (_) {
          // Keep the original record intact if cleanup itself fails.
        }
      }
      if (!mounted) return;
      setState(() => _saving = false);
      _showError('Could not save record: $error');
    }
  }

  Future<void> _delete() async {
    if (_deleting || _saving) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this record?'),
        content: const Text('The record will be hidden but retained for future sync.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await widget.store.delete(widget.entry!.id);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() => _deleting = false);
      _showError('Could not delete record: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = _isIncome ? incomeCategories : expenseCategories;
    final savedBill = widget.entry?.billFile ?? '';
    final photo = _newPhoto ??
        (savedBill.isEmpty ? null : widget.store.billFile(savedBill).path);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entry == null ? 'Add record' : 'Edit record'),
        actions: [
          if (widget.entry != null)
            IconButton(
              tooltip: 'Delete record',
              color: Theme.of(context).colorScheme.error,
              onPressed: _saving || _deleting ? null : _delete,
              icon: const Icon(Icons.delete),
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Expense')),
                  ButtonSegment(value: true, label: Text('Income')),
                ],
                selected: {_isIncome},
                onSelectionChanged: _saving || _deleting
                    ? null
                    : (value) => setState(() {
                          _isIncome = value.first;
                          _category = (_isIncome ? incomeCategories : expenseCategories).first;
                        }),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _amount,
                autofocus: widget.entry == null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Amount (LKR)'),
                validator: (v) {
                  final cents = parseCents(v ?? '');
                  return cents == null || cents <= 0
                      ? 'Enter an amount greater than zero (up to 2 decimals)'
                      : null;
                },
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                key: ValueKey(_isIncome),
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final c in categories)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: _saving || _deleting ? null : (v) {
                  if (v != null) setState(() => _category = v);
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _note,
                textInputAction: _isIncome ? TextInputAction.next : TextInputAction.done,
                decoration: const InputDecoration(labelText: 'Reason or shop'),
              ),
              if (_isIncome) const SizedBox(height: 14),
              if (_isIncome)
                TextFormField(
                  controller: _tax,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Tax deducted (leave empty if none)',
                  ),
                  validator: (v) {
                    if ((v ?? '').trim().isEmpty) return null;
                    final tax = parseCents(v!);
                    if (tax == null) return 'Enter a valid amount';
                    final income = parseCents(_amount.text);
                    if (income != null && tax > income) {
                      return 'Tax cannot exceed the income amount';
                    }
                    return null;
                  },
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today),
                title: Text(formatDate(_date)),
                onTap: _saving || _deleting ? null : _pickDate,
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving || _deleting ? null : () => _pickPhoto(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera),
                      label: const Text('Take bill photo'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving || _deleting ? null : () => _pickPhoto(ImageSource.gallery),
                      icon: const Icon(Icons.image),
                      label: const Text('Choose photo'),
                    ),
                  ),
                ],
              ),
              if (photo != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Semantics(
                    label: 'Attached bill or receipt photo',
                    image: true,
                    child: Image.file(
                      File(photo),
                      height: 240,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Text('Bill photo is unavailable on this device.'),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving || _deleting ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save record'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
