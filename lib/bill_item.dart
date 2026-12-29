/// A verified line item belonging to one bill-backed expense entry.
class BillItemRecord {
  const BillItemRecord({
    required this.id,
    required this.entryId,
    required this.description,
    required this.category,
    required this.quantity,
    required this.amountCents,
    required this.updatedAt,
    required this.verified,
    this.unitPriceCents,
    this.isAdjustment = false,
  });

  final String id;
  final String entryId;
  final String description;
  final String category;
  final int quantity;
  final int amountCents;
  final int? unitPriceCents;
  final int updatedAt;
  final bool verified;
  final bool isAdjustment;

  Map<String, Object?> toMap() => {
        'id': id,
        'entry_id': entryId,
        'description': description,
        'category': category,
        'quantity': quantity,
        'unit_price_cents': unitPriceCents,
        'amount_cents': amountCents,
        'updated_at': updatedAt,
        'verified': verified ? 1 : 0,
        'is_adjustment': isAdjustment ? 1 : 0,
      };

  factory BillItemRecord.fromMap(Map<String, Object?> map) => BillItemRecord(
        id: map['id'] as String,
        entryId: map['entry_id'] as String,
        description: map['description'] as String,
        category: map['category'] as String,
        quantity: (map['quantity'] as num).toInt(),
        unitPriceCents: (map['unit_price_cents'] as num?)?.toInt(),
        amountCents: (map['amount_cents'] as num).toInt(),
        updatedAt: (map['updated_at'] as num).toInt(),
        verified: (map['verified'] as num).toInt() == 1,
        isAdjustment: (map['is_adjustment'] as num).toInt() == 1,
      );
}
