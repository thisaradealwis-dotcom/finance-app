import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../bills.dart';
import '../entry.dart';
import '../matching.dart';
import '../sms.dart';
import '../store.dart';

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
  String? _newPhotoExtension;
  Uint8List? _newPhotoBytes;
  Uint8List? _savedPhotoBytes;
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
    if (e != null && e.billFile.isNotEmpty) {
      _loadSavedPhoto(e.billFile);
    }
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

  Future<void> _loadSavedPhoto(String name) async {
    try {
      final bytes = await widget.store.readBillBytes(name);
      if (mounted) setState(() => _savedPhotoBytes = bytes);
    } catch (_) {
      if (mounted) _showError('The stored bill photo could not be decrypted.');
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final photo = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2000,
        imageQuality: 85,
      );
      if (photo == null) return;
      final temporaryPhoto = File(photo.path);
      final bytes = await temporaryPhoto.readAsBytes();
      final extension = p.extension(photo.path);
      // image_picker returns a temporary plaintext copy. Keep the selected
      // image only in memory until Store writes its encrypted representation.
      try {
        await temporaryPhoto.delete();
      } catch (_) {
        if (mounted) {
          _showError('Could not securely remove the temporary photo. Please retry.');
        }
        return;
      }
      if (mounted) {
        setState(() {
          _newPhotoExtension = extension;
          _newPhotoBytes = bytes;
        });
      }
    } catch (_) {
      if (mounted) _showError('Could not select photo.');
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

  /// If a new bill photo matches an expense already recorded, attach it to
  /// that expense instead of creating a duplicate transaction.
  Future<Object?> _billOwner(int cents) async {
    final candidates = billCandidates(
      await widget.store.all(),
      cents,
      _date,
    );
    if (candidates.isEmpty) return 'new';

    return showDialog<Object>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Is this bill for a payment already recorded?'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final candidate in candidates)
                ListTile(
                  title: Text(candidate.note.isEmpty
                      ? candidate.category
                      : candidate.note),
                  subtitle: Text(
                    '${candidate.date} · LKR ${formatCents(candidate.amountCents)}',
                  ),
                  onTap: () => Navigator.pop(context, candidate),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'new'),
            child: const Text('Create new expense'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _attachBillToExisting(Entry owner) async {
    String? bill;
    try {
      bill = await widget.store.keepBillBytes(
        _newPhotoBytes!,
        extension: _newPhotoExtension,
      );
      await widget.store.save(Entry(
        id: owner.id,
        isIncome: owner.isIncome,
        amountCents: owner.amountCents,
        category: owner.category,
        date: owner.date,
        note: owner.note,
        taxCents: owner.taxCents,
        billFile: bill,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        deleted: owner.deleted,
      ));
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (bill != null) {
        try {
          await widget.store.removeBill(bill);
        } catch (_) {
          // Keep the original ledger record intact if cleanup fails.
        }
      }
      if (!mounted) return;
      setState(() => _saving = false);
      _showError('Could not attach the bill to the recorded payment.');
    }
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    if (widget.entry == null && !_isIncome && _newPhotoBytes != null) {
      Object? owner;
      try {
        owner = await _billOwner(parseCents(_amount.text)!);
      } catch (_) {
        if (mounted) {
          setState(() => _saving = false);
          _showError('Could not check whether this bill matches an existing payment.');
        }
        return;
      }
      if (owner == null) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      if (owner is Entry) {
        await _attachBillToExisting(owner);
        return;
      }
    }
    if (widget.entry == null && !_isIncome && !await _confirmNotRepeated()) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    String? newBill;
    final oldBill = widget.entry?.billFile ?? '';
    try {
      var bill = oldBill;
      if (_newPhotoBytes != null) {
        newBill = await widget.store.keepBillBytes(
          _newPhotoBytes!,
          extension: _newPhotoExtension,
        );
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
      if (mounted) {
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (newBill != null) {
        try {
          await widget.store.removeBill(newBill);
        } catch (_) {
          // Keep the original record intact if cleanup itself fails.
        }
      }
      if (!mounted) return;
      setState(() => _saving = false);
      _showError('Could not save the record. Your existing records were kept.');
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
    } catch (_) {
      if (!mounted) return;
      setState(() => _deleting = false);
      _showError('Could not delete the record. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = _isIncome ? incomeCategories : expenseCategories;
    final photoBytes = _newPhotoBytes ?? _savedPhotoBytes;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entry == null ? 'Add record' : 'Edit record'),
        actions: [
          if (widget.entry != null)
            IconButton(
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
              TextFormField(
                controller: _amount,
                autofocus: widget.entry == null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: _isIncome ? 'Net amount received (LKR)' : 'Amount (LKR)',
                  helperText: _isIncome
                      ? 'Enter cash received after tax. Add tax deducted separately; tax reporting calculates gross income as net plus tax.'
                      : null,
                ),
                validator: (v) {
                  final cents = parseCents(v ?? '');
                  return cents == null || cents <= 0
                      ? 'Enter an amount greater than zero (up to 2 decimals)'
                      : null;
                },
              ),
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
              TextFormField(
                controller: _note,
                decoration: const InputDecoration(labelText: 'Reason or shop'),
              ),
              if (_isIncome)
                TextFormField(
                  controller: _tax,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Tax deducted (leave empty if none)',
                  ),
                  validator: (v) {
                    if ((v ?? '').trim().isEmpty) return null;
                    final tax = parseCents(v!);
                    if (tax == null) return 'Enter a valid amount';
                    final income = parseCents(_amount.text);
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
              if (photoBytes != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Image.memory(
                    photoBytes,
                    height: 240,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) =>
                        const Text('Bill photo is unavailable on this device.'),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving || _deleting ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
