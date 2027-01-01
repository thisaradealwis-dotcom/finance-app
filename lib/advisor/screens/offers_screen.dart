import 'package:flutter/material.dart';

import '../../core/design.dart';
import '../../core/store.dart';

/// Saved promotions from SMS and the email file. They are never records.
class OffersScreen extends StatefulWidget {
  const OffersScreen({super.key, required this.store});
  final Store store;

  @override
  State<OffersScreen> createState() => _OffersScreenState();
}

class _OffersScreenState extends State<OffersScreen> {
  List<Map<String, Object?>>? _offers;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final offers = await widget.store.smsOffers();
    if (mounted) setState(() => _offers = offers);
  }

  @override
  Widget build(BuildContext context) {
    final offers = _offers;
    return Scaffold(
      appBar: AppBar(title: const Text('Offers')),
      body: offers == null
          ? const Center(child: CircularProgressIndicator())
          : offers.isEmpty
              ? const EmptyState(
                  icon: Icons.local_offer_outlined,
                  title: 'No offers saved',
                  message: 'Promotions appear here after you read SMS or import the email file.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: offers.length,
                  itemBuilder: (context, i) {
                    final offer = offers[i];
                    final date = DateTime.fromMillisecondsSinceEpoch(offer['received_at'] as int)
                        .toString()
                        .substring(0, 10);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        child: ListTile(
                          title: Text('${offer['masked_body']}'),
                          subtitle: Text('${'${offer['sender_key']}'.toLowerCase()}  ·  $date'),
                          trailing: IconButton(
                            tooltip: 'Dismiss offer',
                            icon: const Icon(Icons.close),
                            onPressed: () async {
                              await widget.store.dismissSmsOffer('${offer['id']}');
                              await _load();
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
