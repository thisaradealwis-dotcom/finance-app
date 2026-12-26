import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../entry.dart';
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
  String? _newPhoto;
  bool _saving = false;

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

  Future<void> _pickPhoto(ImageSource source) async {
    final photo = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2000,
      imageQuality: 85,
    );
    if (photo != null && mounted) setState(() => _newPhoto = photo.path);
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

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      var bill = widget.entry?.billFile ?? '';
      if (_newPhoto != null) bill = await widget.store.keepBill(_newPhoto!);
      await widget.store.save(Entry(
        id: widget.entry?.id ?? newId(),
        isIncome: _isIncome,
        amountCents: parseCents(_amount.text)!,
        category: _category,
        date: formatDate(_date),
        note: _note.text.trim(),
        taxCents: _isIncome ? parseCents(_tax.text) ?? 0 : 0,
        billFile: bill,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save: $error')),
      );
    }
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this record?'),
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
    if (yes != true) return;
    await widget.store.delete(widget.entry!.id);
    if (mounted) Navigator.of(context).pop();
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
            IconButton(onPressed: _delete, icon: const Icon(Icons.delete)),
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
                onSelectionChanged: (value) => setState(() {
                  _isIncome = value.first;
                  _category = (_isIncome ? incomeCategories : expenseCategories).first;
                }),
              ),
              TextFormField(
                controller: _amount,
                autofocus: widget.entry == null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount (LKR)'),
                validator: (v) {
                  final cents = parseCents(v ?? '');
                  return cents == null || cents == 0 ? 'Enter an amount' : null;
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
                onChanged: (v) => _category = v!,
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
                  validator: (v) => (v ?? '').trim().isEmpty || parseCents(v!) != null
                      ? null
                      : 'Enter a number',
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today),
                title: Text(formatDate(_date)),
                onTap: _pickDate,
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickPhoto(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera),
                      label: const Text('Take bill photo'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickPhoto(ImageSource.gallery),
                      icon: const Icon(Icons.image),
                      label: const Text('Choose photo'),
                    ),
                  ),
                ],
              ),
              if (photo != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Image.file(File(photo), height: 240),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
