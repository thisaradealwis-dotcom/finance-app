import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../bill_item.dart';
import '../../entry.dart';
import '../../store.dart';

/// Read-only view of a saved bill photo and its verified item lines.
class BillExpenseDetailsScreen extends StatelessWidget {
  const BillExpenseDetailsScreen({
    super.key,
    required this.store,
    required this.entry,
  });

  final Store store;
  final Entry entry;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Bill details')),
        body: FutureBuilder<List<Object>>(
          future: Future.wait<Object>([
            store.billItems(entry.id),
            store.readBillBytes(entry.billFile).catchError((_) => Uint8List(0)),
          ]),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Could not load bill details: ${snapshot.error}'));
            }
            final items = snapshot.data![0] as List<BillItemRecord>;
            final photoBytes = snapshot.data![1] as Uint8List;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(entry.category,
                    style: Theme.of(context).textTheme.titleLarge),
                Text('${entry.date}${entry.note.isEmpty ? '' : ' · ${entry.note}'}'),
                const SizedBox(height: 12),
                if (photoBytes.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      photoBytes,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const ListTile(
                        leading: Icon(Icons.broken_image_outlined),
                        title: Text('Bill photo is unavailable'),
                      ),
                    ),
                  )
                else
                  const ListTile(
                    leading: Icon(Icons.image_not_supported_outlined),
                    title: Text('Bill photo is unavailable'),
                  ),
                const SizedBox(height: 18),
                const Text('Verified item lines',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                if (items.isEmpty)
                  const Text('No item-level details were saved for this expense.')
                else
                  for (final item in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.description),
                      subtitle: Text(
                        '${item.isAdjustment ? 'Adjustment' : item.category} · Qty ${item.quantity}'
                        '${item.unitPriceCents == null ? '' : ' · LKR ${formatCents(item.unitPriceCents!)} each'}',
                      ),
                      trailing: Text('LKR ${formatCents(item.amountCents)}'),
                    ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Expense total',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                    Text(
                      'LKR ${formatCents(entry.amountCents)}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      );
}
