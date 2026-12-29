import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'financial_intelligence.dart';

/// Local LiteRT-LM bridge. Only allowlisted engine-generated evidence is sent
/// to the native runtime; no raw ledger rows or user-entered labels are passed.
class LiteRtLmService {
  static const MethodChannel _channel = MethodChannel('finance/litertLm');

  static const Set<String> _allowedInsightIds = {
    'no-ledger-data',
    'negative-cash-flow',
    'positive-cash-flow',
    'largest-expense-category',
    'limited-history',
    'invalid-transaction-dates',
    'possible-recurring-expenses',
    'monthly-run-rate',
    'overdue-commitments',
    'upcoming-commitments',
    'missing-interest-rates',
    'recurring-payment-candidates',
    'recurring-transfer-candidates',
    'confirmed-account-transfers',
    'possible-transfer-review',
    'debt-position-summary',
    'unusual-expense-amounts',
    'spending-pace-above-average',
  };

  static const Set<String> _allowedEvidenceKeys = {
    'income_cents',
    'expense_cents',
    'net_cents',
    'category_expense_cents',
    'months_with_data',
    'excluded_records',
    'candidate_groups',
    'matched_transactions',
    'average_income_cents',
    'average_expense_cents',
    'average_net_cents',
    'overdue_amount_cents',
    'upcoming_due_cents',
    'accounts_missing_interest_rate',
    'candidate_count',
    'occurrence_count',
    'expected_next_30_days_cents',
    'transfer_candidate_count',
    'transfer_occurrence_count',
    'expected_transfer_30_days_cents',
    'expected_transfer_count',
    'confirmed_lines',
    'paired_transfers',
    'unpaired_lines',
    'outflow_cents',
    'inflow_cents',
    'review_candidates',
    'outstanding_cents',
    'monthly_interest_cents',
    'scheduled_monthly_payment_cents',
    'missing_interest_rates',
    'missing_payment_amounts',
    'unusual_count',
    'categories_above_average',
  };

  Future<String> status() async {
    try {
      final value = await _channel.invokeMapMethod<String, Object?>('status')
          .timeout(const Duration(seconds: 10));
      return value?['status'] as String? ?? 'unavailable';
    } on PlatformException {
      return 'unavailable';
    } on TimeoutException {
      return 'unavailable';
    }
  }

  Future<bool> selectModel() async {
    try {
      return await _channel.invokeMethod<bool>('selectModel')
              .timeout(const Duration(minutes: 10)) ??
          false;
    } on PlatformException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<String?> explain(List<FinancialInsight> insights) async {
    final safe = insights
        .where((item) => _allowedInsightIds.contains(item.id))
        .take(8)
        .map((item) => <String, Object>{
              'id': item.id,
              'severity': const {'info', 'warning', 'high'}.contains(item.severity)
                  ? item.severity
                  : 'info',
              'evidence': <String, int>{
                for (final entry in item.evidence.entries)
                  if (_allowedEvidenceKeys.contains(entry.key))
                    entry.key: entry.value,
              },
            })
        .toList(growable: false);
    if (safe.isEmpty) return null;

    final prompt = 'You are a cautious personal finance explainer. Explain only '
        'the pre-calculated observations in this JSON. Do not recalculate '
        'amounts, invent facts, assume missing data, recommend payment amounts, '
        'or claim to be a licensed adviser. State that figures reflect recorded '
        'data only. Use simple English and fewer than 180 words. '
        'Observations: ${jsonEncode(safe)}';
    try {
      final response = await _channel.invokeMapMethod<String, Object?>(
        'explain',
        {'prompt': prompt},
      ).timeout(const Duration(minutes: 3));
      if (response?['status'] != 'success') return null;
      final value = response?['text'];
      if (value is! String) return null;
      final clean = value.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '').trim();
      if (clean.isEmpty) return null;
      return clean.length > 2000 ? clean.substring(0, 2000) : clean;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
