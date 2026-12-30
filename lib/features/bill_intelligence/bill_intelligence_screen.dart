import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../entry.dart';
import 'bill_intelligence.dart';

/// Review screen for OCR text supplied by the photo-scanning layer.
///
/// This widget does not access the camera, files or database. Claude's OCR
/// integration supplies [ocrText]; this screen turns its text into editable
/// item lines and returns a draft only after explicit user verification.
class BillIntelligenceScreen extends StatefulWidget {
  const BillIntelligenceScreen({
    super.key,
    required this.ocrText,
    required this.onConfirm,
    this.photoPath,
    this.photoBytes,
    this.photoPreviewBuilder,
  });

  final String ocrText;
  final ValueChanged<BillOcrDraft> onConfirm;
  final String? photoPath;
  final Uint8List? photoBytes;
  final Widget Function(Uint8List bytes)? photoPreviewBuilder;

  @override
  State<BillIntelligenceScreen> createState() => _BillIntelligenceScreenState();
}

class _BillIntelligenceScreenState extends State<BillIntelligenceScreen> {
  late BillOcrDraft _draft;
  final _parser = BillTextParser();

  @override
  void initState() {
    super.initState();
    _draft = _parser.parse(widget.ocrText);
  }

  void _replaceItem(int index, BillItemDraft item) {
    final items = [..._draft.items];
    items[index] = item;
    setState(() => _draft = _draft.copyWith(items: items));
  }

  void _addItem() {
    final id = 'manual-${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _draft = _draft.copyWith(items: [
        ..._draft.items,
        BillItemDraft(id: id, description: '', amountCents: 0),
      ]);
    });
  }

  void _removeItem(int index) {
    final items = [..._draft.items]..removeAt(index);
    setState(() => _draft = _draft.copyWith(items: items));
  }

  void _dismissUnresolvedLine(String line) {
    final lines = [..._draft.unresolvedLines]..remove(line);
    setState(() => _draft = _draft.copyWith(unresolvedLines: lines));
  }

  void _setBillTotal(String value) {
    final cents = parseCents(value);
    setState(() {
      _draft = _draft.copyWith(
        billTotalCents: cents,
        clearBillTotal: cents == null,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final mismatch = _draft.billTotalCents != null && !_draft.totalMatches;
    return Scaffold(
      appBar: AppBar(title: const Text('Review bill items')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Check every item against the bill photo. OCR can misread names, '
            'quantities and prices. Nothing is saved until you confirm.',
          ),
          const SizedBox(height: 16),
          if (widget.photoBytes != null || widget.photoPath != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Original bill photo — pinch to zoom',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    InteractiveViewer(
                      minScale: 1,
                      maxScale: 4,
                      child: widget.photoBytes != null
                          ? widget.photoPreviewBuilder?.call(widget.photoBytes!) ??
                              Image.memory(
                                widget.photoBytes!,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text(
                                  'The original photo could not be displayed. The encrypted attachment is retained.',
                                ),
                              )
                          : Image.file(
                              File(widget.photoPath!),
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const Text(
                                'The original photo could not be displayed. The private attachment is retained.',
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_draft.items.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text('No item lines were confidently detected. Add them manually.'),
              ),
            ),
          for (var index = 0; index < _draft.items.length; index++)
            _itemCard(index, _draft.items[index]),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _addItem,
              icon: const Icon(Icons.add),
              label: const Text('Add item'),
            ),
          ),
          const Divider(),
          TextFormField(
            initialValue: _draft.billTotalCents == null
                ? ''
                : formatCents(_draft.billTotalCents!),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Bill total (LKR)',
              helperText: 'Enter the printed grand total, including any tax or charges.',
            ),
            onChanged: _setBillTotal,
          ),
          const SizedBox(height: 8),
          _totalRow('Sum of item lines', _draft.itemsTotalCents),
          if (_draft.billTotalCents != null)
            _totalRow('Difference', _draft.itemsTotalCents - _draft.billTotalCents!),
          if (mismatch)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'The item sum does not match the bill total. Correct the lines '
                'or add missing items before confirming.',
                style: TextStyle(color: Colors.red),
              ),
            ),
          if (_draft.unresolvedLines.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Lines needing manual attention',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const Text('Check each line against the photo. Add purchased items, '
                'or mark the line as non-item text such as a store heading.'),
            for (final line in _draft.unresolvedLines)
              ListTile(
                dense: true,
                leading: const Icon(Icons.warning_amber),
                title: Text(line),
                trailing: IconButton(
                  tooltip: 'Mark as non-item text',
                  icon: const Icon(Icons.check_circle_outline),
                  onPressed: () => _dismissUnresolvedLine(line),
                ),
              ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _draft.canConfirm
                ? () => widget.onConfirm(_draft)
                : null,
            child: const Text('Confirm verified items'),
          ),
          const SizedBox(height: 8),
          Text(
            'Confirmation requires every item to be checked, all uncertain '
            'lines reviewed, and an exact match with the bill total.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _itemCard(int index, BillItemDraft item) {
    return Card(
      key: ValueKey(item.id),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            TextFormField(
              initialValue: item.description,
              decoration: InputDecoration(
                labelText: 'Item ${index + 1}',
                suffixIcon: IconButton(
                  tooltip: 'Remove item',
                  onPressed: () => _removeItem(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
              onChanged: (value) => _replaceItem(
                index,
                item.copyWith(description: value, verified: false),
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: item.category,
              decoration: const InputDecoration(labelText: 'Item category'),
              items: [
                for (final category in expenseCategories)
                  DropdownMenuItem(value: category, child: Text(category)),
              ],
              onChanged: (value) {
                if (value != null) {
                  _replaceItem(
                    index,
                    item.copyWith(category: value, verified: false),
                  );
                }
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: item.quantity.toString(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Quantity'),
                    onChanged: (value) {
                      final quantity = int.tryParse(value);
                      final valid = quantity != null &&
                          quantity > 0 &&
                          quantity <= 999;
                      _replaceItem(
                        index,
                        item.copyWith(
                          quantity: valid ? quantity : item.quantity,
                          quantityValid: valid,
                          verified: false,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    initialValue: item.unitPriceCents == null
                        ? ''
                        : formatCents(item.unitPriceCents!),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Unit price (LKR)'),
                    onChanged: (value) {
                      final empty = value.trim().isEmpty;
                      final cents = parseCents(value);
                      final valid = empty || (cents != null && cents > 0);
                      _replaceItem(
                        index,
                        item.copyWith(
                          unitPriceCents: valid ? cents : item.unitPriceCents,
                          clearUnitPrice: empty,
                          unitPriceValid: valid,
                          verified: false,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              initialValue: item.amountCents == 0
                  ? ''
                  : item.amountCents < 0
                      ? '-${formatCents(-item.amountCents)}'
                      : formatCents(item.amountCents),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: item.isAdjustment
                    ? 'Adjustment amount (LKR)'
                    : 'Line total (LKR)',
                helperText: item.isAdjustment
                    ? 'Discounts are negative; taxes and charges are positive.'
                    : null,
              ),
              onChanged: (value) {
                final cents = parseSignedCents(value);
                final valid = cents != null &&
                    (item.isAdjustment ? cents != 0 : cents > 0);
                _replaceItem(
                  index,
                  item.copyWith(
                    amountCents: valid ? cents : item.amountCents,
                    amountValid: valid,
                    verified: false,
                  ),
                );
              },
            ),
            if (!item.lineTotalConsistent)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Quantity × unit price must equal the line total.',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
              ),
            CheckboxListTile(
              key: ValueKey('bill-item-verify-${item.id}'),
              contentPadding: EdgeInsets.zero,
              value: item.verified,
              title: const Text('I checked this item against the photo'),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (checked) => _replaceItem(
                index,
                item.copyWith(verified: checked ?? false),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _totalRow(String label, int cents) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label),
            Text('LKR ${formatCents(cents)}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      );
}
