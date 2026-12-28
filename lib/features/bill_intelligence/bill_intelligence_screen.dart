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
  });

  final String ocrText;
  final ValueChanged<BillOcrDraft> onConfirm;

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
    setState(() {
      _draft = _draft.copyWith(items: [
        ..._draft.items,
        const BillItemDraft(description: '', amountCents: 0),
      ]);
    });
  }

  void _removeItem(int index) {
    final items = [..._draft.items]..removeAt(index);
    setState(() => _draft = _draft.copyWith(items: items));
  }

  void _setBillTotal(String value) {
    final cents = parseCents(value);
    setState(() {
      _draft = _draft.copyWith(
        billTotalCents: cents,
        clearBillTotal: value.trim().isEmpty,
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
            key: ValueKey('bill-total-${_draft.billTotalCents}'),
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
            const Text('These OCR lines were not converted into items. Check the photo and add any purchased items above.'),
            for (final line in _draft.unresolvedLines)
              ListTile(
                dense: true,
                leading: const Icon(Icons.warning_amber),
                title: Text(line),
              ),
            const Text(
              'Confirm only after checking that none of these lines is a missing purchased item.',
              style: TextStyle(fontWeight: FontWeight.w600),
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
            'Confirmation requires every item to be marked checked, no '
            'unresolved OCR lines, and an exact match with the bill total.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _itemCard(int index, BillItemDraft item) {
    return Card(
      key: ValueKey('bill-item-$index'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            TextFormField(
              key: ValueKey('item-description-$index-${item.description}'),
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
            TextFormField(
              key: ValueKey('item-amount-$index-${item.amountCents}'),
              initialValue: item.amountCents > 0
                  ? formatCents(item.amountCents)
                  : '',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Line total (LKR)'),
              onChanged: (value) {
                final cents = parseCents(value);
                if (cents != null) {
                  _replaceItem(index, item.copyWith(
                    amountCents: cents,
                    verified: false,
                  ));
                } else {
                  _replaceItem(index, item.copyWith(verified: false));
                }
              },
            ),
            CheckboxListTile(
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
