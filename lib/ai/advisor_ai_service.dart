import 'dart:convert';

import 'package:flutter/services.dart';

enum AdvisorModelProvider { geminiNano, liteRtLm }

class AdvisorModelAvailability {
  const AdvisorModelAvailability({
    required this.status,
    required this.available,
    this.modelBytes = 0,
  });

  final String status;
  final bool available;
  final int modelBytes;

  factory AdvisorModelAvailability.fromPlatform(Object? value) {
    final map = value is Map ? value : const <Object?, Object?>{};
    return AdvisorModelAvailability(
      status: map['status']?.toString() ?? 'unknown',
      available: map['available'] == true,
      modelBytes: map['modelBytes'] is num ? (map['modelBytes'] as num).toInt() : 0,
    );
  }
}

/// The model only maps a question to a small, fixed intent vocabulary.
/// Financial calculations and all access to ledger records stay in Dart.
class AdvisorAiService {
  const AdvisorAiService();

  static const MethodChannel _channel = MethodChannel('finance/advisor_ai');

  Future<AdvisorModelAvailability> checkStatus(AdvisorModelProvider provider) async {
    final method = provider == AdvisorModelProvider.geminiNano
        ? 'geminiStatus'
        : 'liteRtStatus';
    final value = await _channel.invokeMethod<Object?>(method);
    return AdvisorModelAvailability.fromPlatform(value);
  }

  Future<AdvisorModelAvailability> downloadGeminiNano() async {
    final value = await _channel.invokeMethod<Object?>('geminiDownload');
    return AdvisorModelAvailability.fromPlatform(value);
  }

  Future<AdvisorModelAvailability?> importLiteRtModel() async {
    final value = await _channel.invokeMethod<Object?>('pickLiteRtModel');
    if (value == false || value == null) return null;
    return AdvisorModelAvailability.fromPlatform(value);
  }

  Future<String> classifyQuestion(
    AdvisorModelProvider provider,
    String question,
  ) async {
    final trimmed = question.trim();
    if (trimmed.isEmpty || trimmed.length > 1000) {
      throw ArgumentError('Question must contain between 1 and 1,000 characters.');
    }

    // No ledger values, merchant history, account identifiers or transaction
    // records are included. The model sees only the user's current question.
    final prompt = '''
You classify a question for a private personal-finance app.
Return exactly one JSON object and no markdown, with keys "intent" and "category".
Allowed intent values:
income, expenses, cash_flow, current_month, previous_month,
overdue_bills, upcoming_bills, debt, transfers, recurring,
unusual_transactions, spending_trends, forecast, largest_category,
category_expenses, unknown.
Recognise natural English, Sinhala and Tamil phrasing.
Use category_expenses only when the user asks about one named spending category.
Copy the category wording from the question exactly; do not invent or translate it.
For every other intent set category to an empty string.
Do not calculate, estimate, advise, invent records, or answer the question.
If the intent is unclear, return {"intent":"unknown","category":""}.
Question: $trimmed
''';

    final method = provider == AdvisorModelProvider.geminiNano
        ? 'geminiGenerate'
        : 'liteRtGenerate';
    final result = await _channel.invokeMethod<String>(
      method,
      <String, Object?>{'prompt': prompt},
    );
    return result ?? '';
  }

  /// Converts model output into a canonical local question. Unknown or
  /// ungrounded categories are rejected rather than trusted.
  static String? canonicalQuestion(
    String modelOutput,
    Iterable<String> localCategories,
  ) {
    final start = modelOutput.indexOf('{');
    final end = modelOutput.lastIndexOf('}');
    if (start < 0 || end <= start) return null;

    try {
      final decoded = jsonDecode(modelOutput.substring(start, end + 1));
      if (decoded is! Map<String, dynamic>) return null;
      final intent = decoded['intent'];
      if (intent is! String) return null;

      const canonical = <String, String>{
        'income': 'income',
        'expenses': 'expenses',
        'cash_flow': 'cash flow',
        'current_month': 'this month',
        'previous_month': 'last month',
        'overdue_bills': 'overdue bills',
        'upcoming_bills': 'upcoming bills',
        'debt': 'debt',
        'transfers': 'transfers',
        'recurring': 'recurring payments',
        'unusual_transactions': 'unusual transactions',
        'spending_trends': 'spending trend',
        'forecast': 'forecast',
        'largest_category': 'largest category',
      };
      if (canonical.containsKey(intent)) return canonical[intent];
      if (intent != 'category_expenses') return null;

      final requested = decoded['category'];
      if (requested is! String || requested.trim().isEmpty) return null;
      final normalized = _normaliseCategory(requested);
      for (final category in localCategories) {
        if (_normaliseCategory(category) == normalized) {
          return 'spending in $category';
        }
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  static String _normaliseCategory(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\s\u0D80-\u0DFF\u0B80-\u0BFF]'), '')
      .replaceAll(RegExp(r'\s+'), ' ');
}
