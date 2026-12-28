import '../../entry.dart';

/// A single candidate item extracted from bill OCR text.
class BillItemDraft {
  const BillItemDraft({
    required this.id,
    required this.description,
    required this.amountCents,
    this.quantity = 1,
    this.unitPriceCents,
    this.category = 'Other',
    this.isAdjustment = false,
    this.amountValid = true,
    this.quantityValid = true,
    this.unitPriceValid = true,
    this.verified = false,
  });

  final String id;
  final String description;
  final int amountCents;
  final int quantity;
  final int? unitPriceCents;
  final String category;
  final bool isAdjustment;
  final bool amountValid;
  final bool quantityValid;
  final bool unitPriceValid;
  final bool verified;

  BillItemDraft copyWith({
    String? description,
    int? amountCents,
    int? quantity,
    int? unitPriceCents,
    bool clearUnitPrice = false,
    String? category,
    bool? isAdjustment,
    bool? amountValid,
    bool? quantityValid,
    bool? unitPriceValid,
    bool? verified,
  }) =>
      BillItemDraft(
        id: id,
        description: description ?? this.description,
        amountCents: amountCents ?? this.amountCents,
        quantity: quantity ?? this.quantity,
        unitPriceCents:
            clearUnitPrice ? null : (unitPriceCents ?? this.unitPriceCents),
        category: category ?? this.category,
        isAdjustment: isAdjustment ?? this.isAdjustment,
        amountValid: amountValid ?? this.amountValid,
        quantityValid: quantityValid ?? this.quantityValid,
        unitPriceValid: unitPriceValid ?? this.unitPriceValid,
        verified: verified ?? this.verified,
      );
}

/// Parsed receipt data. It is deliberately separate from [Entry] and the
/// database: parsing never writes a financial record.
class BillOcrDraft {
  const BillOcrDraft({
    required this.rawText,
    required this.items,
    required this.unresolvedLines,
    this.billTotalCents,
  });

  final String rawText;
  final List<BillItemDraft> items;
  final List<String> unresolvedLines;
  final int? billTotalCents;

  int get itemsTotalCents =>
      items.fold(0, (sum, item) => sum + item.amountCents);

  bool get allItemsVerified => items.isNotEmpty && items.every(
        (item) =>
            item.verified &&
            item.description.trim().isNotEmpty &&
            item.category.trim().isNotEmpty &&
            item.amountValid &&
            item.quantityValid &&
            item.unitPriceValid &&
            item.quantity > 0 &&
            (item.isAdjustment
                ? item.amountCents != 0
                : item.amountCents > 0),
      );

  bool get totalMatches =>
      billTotalCents != null && itemsTotalCents == billTotalCents;

  bool get canConfirm =>
      allItemsVerified && unresolvedLines.isEmpty && totalMatches;

  BillOcrDraft copyWith({
    List<BillItemDraft>? items,
    List<String>? unresolvedLines,
    int? billTotalCents,
    bool clearBillTotal = false,
  }) =>
      BillOcrDraft(
        rawText: rawText,
        items: items ?? this.items,
        unresolvedLines: unresolvedLines ?? this.unresolvedLines,
        billTotalCents:
            clearBillTotal ? null : (billTotalCents ?? this.billTotalCents),
      );
}

/// Conservative, offline parser for common printed receipt layouts.
///
/// Purchased items are extracted separately from tax, service charges and
/// discounts. Discounts are represented as negative adjustment rows. Lines
/// that cannot be classified confidently remain visible for manual review.
class BillTextParser {
  static final RegExp _amountAtEnd = RegExp(
    r'^(.*?)(?:\s+)(?:LKR\s*)?(?:Rs\.?\s*)?'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s*$',
    caseSensitive: false,
  );

  static final RegExp _totalLine = RegExp(
    r'^(?:grand\s*total|net\s*total|amount\s*due|balance\s*due|'
    r'total(?:\s+(?:due|payable|amount))?)\s*[:\-]?\s*'
    r'(?=(?:LKR|Rs\.?)?\s*\d)',
    caseSensitive: false,
  );

  static final RegExp _subtotalLine = RegExp(
    r'^sub\s*total\b',
    caseSensitive: false,
  );

  static final RegExp _adjustmentLine = RegExp(
    r'^(?:vat|tax|service\s*charge|delivery\s*fee|packing\s*fee|'
    r'discount|coupon|promotion)\b',
    caseSensitive: false,
  );

  static final RegExp _discountLine = RegExp(
    r'^(?:discount|coupon|promotion)\b',
    caseSensitive: false,
  );

  static final RegExp _nonItemLine = RegExp(
    r'\b(cash|change|card|visa|mastercard|thank\s*you|receipt|'
    r'invoice|date|time|cashier|terminal)\b',
    caseSensitive: false,
  );

  static final RegExp _countLine = RegExp(
    r'^(?:total\s+items?|items?\s+count|no\.?\s+of\s+items?)\b',
    caseSensitive: false,
  );

  static final RegExp _dateOnlyLine = RegExp(
    r'^(?:\d{4}[-/]\d{1,2}[-/]\d{1,2}|'
    r'\d{1,2}[-/]\d{1,2}[-/]\d{2,4})$',
  );

  static final RegExp _timeOnlyLine = RegExp(
    r'^\d{1,2}:\d{2}(?::\d{2})?(?:\s*[AP]M)?$',
    caseSensitive: false,
  );

  static final RegExp _quantityLine = RegExp(
    r'^(.*?)\s+(\d+(?:\.\d+)?)\s*[xX@]\s*'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s+'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s*$',
    caseSensitive: false,
  );

  static final RegExp _quantityColumnLine = RegExp(
    r'^(.*?)\s+(\d+(?:\.\d+)?)\s+'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s+'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s*
    r'^(.*?)\s+(\d+(?:\.\d+)?)\s*[xX@]\s*'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s*$',
    caseSensitive: false,
  );

  BillOcrDraft parse(String rawText) {
    final items = <BillItemDraft>[];
    final unresolved = <String>[];
    int? total;
    var lineNumber = 0;

    for (final original in rawText.split(RegExp(r'\r?\n'))) {
      lineNumber++;
      final line = original.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (line.isEmpty) continue;

      if (_totalLine.hasMatch(line)) {
        final amount = _lastAmount(line);
        if (amount != null) total = amount;
        continue;
      }

      if (_subtotalLine.hasMatch(line)) continue;

      if (_adjustmentLine.hasMatch(line)) {
        final match = _amountAtEnd.firstMatch(line);
        if (match != null) {
          final description = match.group(1)!.trim();
          final amount = parseCents(match.group(2)!);
          if (description.isNotEmpty && amount != null) {
            if (amount == 0) continue;
            final discount = _discountLine.hasMatch(line);
            items.add(BillItemDraft(
              id: 'ocr-$lineNumber',
              description: description,
              amountCents: discount ? -amount : amount,
              isAdjustment: true,
            ));
            continue;
          }
        }
        unresolved.add(line);
        continue;
      }

      if (_nonItemLine.hasMatch(line) ||
          _countLine.hasMatch(line) ||
          _dateOnlyLine.hasMatch(line) ||
          _timeOnlyLine.hasMatch(line)) {
        continue;
      }

      final quantityMatch = _quantityLine.firstMatch(line);
      if (quantityMatch != null) {
        final description = quantityMatch.group(1)!.trim();
        final quantity = double.tryParse(quantityMatch.group(2)!);
        final unit = parseCents(quantityMatch.group(3)!);
        final lineTotal = parseCents(quantityMatch.group(4)!);
        if (description.isNotEmpty &&
            quantity != null &&
            quantity > 0 &&
            quantity == quantity.roundToDouble() &&
            unit != null &&
            lineTotal != null &&
            lineTotal > 0 &&
            quantity <= 999) {
          items.add(BillItemDraft(
            id: 'ocr-$lineNumber',
            description: description,
            quantity: quantity.toInt(),
            unitPriceCents: unit,
            amountCents: lineTotal,
          ));
        } else {
          unresolved.add(line);
        }
        continue;
      }

      final quantityColumnMatch = _quantityColumnLine.firstMatch(line);
      if (quantityColumnMatch != null) {
        final description = quantityColumnMatch.group(1)!.trim();
        final quantity = double.tryParse(quantityColumnMatch.group(2)!);
        final unit = parseCents(quantityColumnMatch.group(3)!);
        final lineTotal = parseCents(quantityColumnMatch.group(4)!);
        if (description.isNotEmpty &&
            quantity != null &&
            quantity > 0 &&
            quantity == quantity.roundToDouble() &&
            unit != null &&
            lineTotal != null &&
            lineTotal > 0 &&
            quantity <= 999) {
          items.add(BillItemDraft(
            id: 'ocr-$lineNumber',
            description: description,
            quantity: quantity.toInt(),
            unitPriceCents: unit,
            amountCents: lineTotal,
          ));
        } else {
          unresolved.add(line);
        }
        continue;
      }

      // Do not misread an incomplete quantity/unit-price row as a single
      // item amount when the printed line total is absent or ambiguous.
      if (_quantityWithoutLineTotal.hasMatch(line) ||
          _quantityColumnWithoutLineTotal.hasMatch(line)) {
        unresolved.add(line);
        continue;
      }

      final match = _amountAtEnd.firstMatch(line);
      if (match != null) {
        final description = match.group(1)!.trim();
        final amount = parseCents(match.group(2)!);
        if (description.isNotEmpty && amount != null && amount > 0) {
          items.add(BillItemDraft(
            id: 'ocr-$lineNumber',
            description: description,
            amountCents: amount,
          ));
          continue;
        }
      }

      unresolved.add(line);
    }

    return BillOcrDraft(
      rawText: rawText,
      items: List.unmodifiable(items),
      unresolvedLines: List.unmodifiable(unresolved),
      billTotalCents: total,
    );
  }

  int? _lastAmount(String line) {
    final matches = RegExp(
      r'(?:LKR\s*|Rs\.?\s*)?'
      r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)',
      caseSensitive: false,
    ).allMatches(line);
    if (matches.isEmpty) return null;
    return parseCents(matches.last.group(1)!);
  }
}

/// Parses an optional leading minus sign for receipt discounts/adjustments.
int? parseSignedCents(String value) {
  final trimmed = value.trim();
  if (trimmed.startsWith('-')) {
    final amount = parseCents(trimmed.substring(1));
    return amount == null ? null : -amount;
  }
  if (trimmed.startsWith('+')) {
    return parseCents(trimmed.substring(1));
  }
  return parseCents(trimmed);
}
,
    caseSensitive: false,
  );

  static final RegExp _quantityColumnWithoutLineTotal = RegExp(
    r'^(.*?)\s+(\d+(?:\.\d+)?)\s+'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s*
    r'^(.*?)\s+(\d+(?:\.\d+)?)\s*[xX@]\s*'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s*$',
    caseSensitive: false,
  );

  BillOcrDraft parse(String rawText) {
    final items = <BillItemDraft>[];
    final unresolved = <String>[];
    int? total;
    var lineNumber = 0;

    for (final original in rawText.split(RegExp(r'\r?\n'))) {
      lineNumber++;
      final line = original.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (line.isEmpty) continue;

      if (_totalLine.hasMatch(line)) {
        final amount = _lastAmount(line);
        if (amount != null) total = amount;
        continue;
      }

      if (_subtotalLine.hasMatch(line)) continue;

      if (_adjustmentLine.hasMatch(line)) {
        final match = _amountAtEnd.firstMatch(line);
        if (match != null) {
          final description = match.group(1)!.trim();
          final amount = parseCents(match.group(2)!);
          if (description.isNotEmpty && amount != null) {
            if (amount == 0) continue;
            final discount = _discountLine.hasMatch(line);
            items.add(BillItemDraft(
              id: 'ocr-$lineNumber',
              description: description,
              amountCents: discount ? -amount : amount,
              isAdjustment: true,
            ));
            continue;
          }
        }
        unresolved.add(line);
        continue;
      }

      if (_nonItemLine.hasMatch(line) ||
          _dateOnlyLine.hasMatch(line) ||
          _timeOnlyLine.hasMatch(line)) {
        continue;
      }

      final quantityMatch = _quantityLine.firstMatch(line);
      if (quantityMatch != null) {
        final description = quantityMatch.group(1)!.trim();
        final quantity = double.tryParse(quantityMatch.group(2)!);
        final unit = parseCents(quantityMatch.group(3)!);
        final lineTotal = parseCents(quantityMatch.group(4)!);
        if (description.isNotEmpty &&
            quantity != null &&
            quantity > 0 &&
            quantity == quantity.roundToDouble() &&
            unit != null &&
            lineTotal != null &&
            lineTotal > 0 &&
            quantity <= 999) {
          items.add(BillItemDraft(
            id: 'ocr-$lineNumber',
            description: description,
            quantity: quantity.toInt(),
            unitPriceCents: unit,
            amountCents: lineTotal,
          ));
          continue;
        }
      }

      // Do not misread a quantity × unit-price line as a single item amount
      // when the printed line total is absent or ambiguous.
      if (_quantityWithoutLineTotal.hasMatch(line)) {
        unresolved.add(line);
        continue;
      }

      final match = _amountAtEnd.firstMatch(line);
      if (match != null) {
        final description = match.group(1)!.trim();
        final amount = parseCents(match.group(2)!);
        if (description.isNotEmpty && amount != null && amount > 0) {
          items.add(BillItemDraft(
            id: 'ocr-$lineNumber',
            description: description,
            amountCents: amount,
          ));
          continue;
        }
      }

      unresolved.add(line);
    }

    return BillOcrDraft(
      rawText: rawText,
      items: List.unmodifiable(items),
      unresolvedLines: List.unmodifiable(unresolved),
      billTotalCents: total,
    );
  }

  int? _lastAmount(String line) {
    final matches = RegExp(
      r'(?:LKR\s*|Rs\.?\s*)?'
      r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)',
      caseSensitive: false,
    ).allMatches(line);
    if (matches.isEmpty) return null;
    return parseCents(matches.last.group(1)!);
  }
}

/// Parses an optional leading minus sign for receipt discounts/adjustments.
int? parseSignedCents(String value) {
  final trimmed = value.trim();
  if (trimmed.startsWith('-')) {
    final amount = parseCents(trimmed.substring(1));
    return amount == null ? null : -amount;
  }
  if (trimmed.startsWith('+')) {
    return parseCents(trimmed.substring(1));
  }
  return parseCents(trimmed);
}
,
    caseSensitive: false,
  );

  static final RegExp _quantityWithoutLineTotal = RegExp(
    r'^(.*?)\s+(\d+(?:\.\d+)?)\s*[xX@]\s*'
    r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)\s*$',
    caseSensitive: false,
  );

  BillOcrDraft parse(String rawText) {
    final items = <BillItemDraft>[];
    final unresolved = <String>[];
    int? total;
    var lineNumber = 0;

    for (final original in rawText.split(RegExp(r'\r?\n'))) {
      lineNumber++;
      final line = original.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (line.isEmpty) continue;

      if (_totalLine.hasMatch(line)) {
        final amount = _lastAmount(line);
        if (amount != null) total = amount;
        continue;
      }

      if (_subtotalLine.hasMatch(line)) continue;

      if (_adjustmentLine.hasMatch(line)) {
        final match = _amountAtEnd.firstMatch(line);
        if (match != null) {
          final description = match.group(1)!.trim();
          final amount = parseCents(match.group(2)!);
          if (description.isNotEmpty && amount != null) {
            if (amount == 0) continue;
            final discount = _discountLine.hasMatch(line);
            items.add(BillItemDraft(
              id: 'ocr-$lineNumber',
              description: description,
              amountCents: discount ? -amount : amount,
              isAdjustment: true,
            ));
            continue;
          }
        }
        unresolved.add(line);
        continue;
      }

      if (_nonItemLine.hasMatch(line) ||
          _dateOnlyLine.hasMatch(line) ||
          _timeOnlyLine.hasMatch(line)) {
        continue;
      }

      final quantityMatch = _quantityLine.firstMatch(line);
      if (quantityMatch != null) {
        final description = quantityMatch.group(1)!.trim();
        final quantity = double.tryParse(quantityMatch.group(2)!);
        final unit = parseCents(quantityMatch.group(3)!);
        final lineTotal = parseCents(quantityMatch.group(4)!);
        if (description.isNotEmpty &&
            quantity != null &&
            quantity > 0 &&
            quantity == quantity.roundToDouble() &&
            unit != null &&
            lineTotal != null &&
            lineTotal > 0 &&
            quantity <= 999) {
          items.add(BillItemDraft(
            id: 'ocr-$lineNumber',
            description: description,
            quantity: quantity.toInt(),
            unitPriceCents: unit,
            amountCents: lineTotal,
          ));
          continue;
        }
      }

      // Do not misread a quantity × unit-price line as a single item amount
      // when the printed line total is absent or ambiguous.
      if (_quantityWithoutLineTotal.hasMatch(line)) {
        unresolved.add(line);
        continue;
      }

      final match = _amountAtEnd.firstMatch(line);
      if (match != null) {
        final description = match.group(1)!.trim();
        final amount = parseCents(match.group(2)!);
        if (description.isNotEmpty && amount != null && amount > 0) {
          items.add(BillItemDraft(
            id: 'ocr-$lineNumber',
            description: description,
            amountCents: amount,
          ));
          continue;
        }
      }

      unresolved.add(line);
    }

    return BillOcrDraft(
      rawText: rawText,
      items: List.unmodifiable(items),
      unresolvedLines: List.unmodifiable(unresolved),
      billTotalCents: total,
    );
  }

  int? _lastAmount(String line) {
    final matches = RegExp(
      r'(?:LKR\s*|Rs\.?\s*)?'
      r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)',
      caseSensitive: false,
    ).allMatches(line);
    if (matches.isEmpty) return null;
    return parseCents(matches.last.group(1)!);
  }
}

/// Parses an optional leading minus sign for receipt discounts/adjustments.
int? parseSignedCents(String value) {
  final trimmed = value.trim();
  if (trimmed.startsWith('-')) {
    final amount = parseCents(trimmed.substring(1));
    return amount == null ? null : -amount;
  }
  if (trimmed.startsWith('+')) {
    return parseCents(trimmed.substring(1));
  }
  return parseCents(trimmed);
}
