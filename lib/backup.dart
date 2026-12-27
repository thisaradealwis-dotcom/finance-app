import 'dart:convert';

import 'due.dart';
import 'entry.dart';

/// Personal finance records exported as text. Bill photos are not included.
class Backup {
  Backup(
    this.entries,
    this.dues, {
    this.financialAccounts = const [],
    this.accountPayments = const [],
    this.recurringBills = const [],
    this.monthlyBudgets = const [],
  });

  final List<Entry> entries;
  final List<Due> dues;
  final List<Map<String, Object?>> financialAccounts;
  final List<Map<String, Object?>> accountPayments;
  final List<Map<String, Object?>> recurringBills;
  final List<Map<String, Object?>> monthlyBudgets;

  String encode() => jsonEncode({
    'app': 'finance_app',
    'format': 3,
    'entries': [for (final e in entries) e.toMap()],
    'dues': [for (final d in dues) d.toMap()],
    'financial_accounts': financialAccounts,
    'account_payments': accountPayments,
    'recurring_bills': recurringBills,
    'monthly_budgets': monthlyBudgets,
  });

  /// Accepts legacy format 1 files and the expanded format 2 structure.
  static Backup decode(String text) {
    const bad = FormatException('This is not a complete or valid backup.');
    try {
      if (text.length > 20 * 1024 * 1024) throw bad;
      final data = jsonDecode(text.trim()) as Map<String, dynamic>;
      final format = data['format'];
      if (data['app'] != 'finance_app' ||
          (format != 1 && format != 2 && format != 3) ||
          data['entries'] is! List || (data['entries'] as List).length > 100000 ||
          data['dues'] is! List || (data['dues'] as List).length > 100000) {
        throw bad;
      }

      bool validFlag(Object? value) => value is int && (value == 0 || value == 1);
      bool validInt(Object? value) => value is int;
      List<Map<String, Object?>> rows(String key) {
        if (format == 1 || (key == 'monthly_budgets' && format < 3)) return [];
        final value = data[key];
        if (value is! List || value.length > 100000) throw bad;
        return value.map((row) => Map<String, Object?>.from(row as Map)).toList();
      }

      final entries = <Entry>[];
      final entryIds = <String>{};
      for (final row in data['entries'] as List) {
        final map = Map<String, Object?>.from(row as Map);
        if (map['id'] is! String ||
            !validFlag(map['is_income']) ||
            !validInt(map['amount_cents']) ||
            map['category'] is! String ||
            map['date'] is! String ||
            (map['note'] != null && map['note'] is! String) ||
            !validInt(map['tax_cents']) ||
            (map['bill_file'] != null && map['bill_file'] is! String) ||
            !validInt(map['updated_at']) ||
            !validFlag(map['deleted'])) throw bad;
        final e = Entry.fromMap(map);
        final safeBillName = e.billFile.isEmpty ||
            (RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(e.billFile) &&
                !e.billFile.contains('..'));
        if (e.id.trim().isEmpty || e.id.length > 100 || !entryIds.add(e.id) ||
            e.amountCents <= 0 || e.amountCents > 1000000000000 ||
            e.category.trim().isEmpty || e.category.trim().length > 80 ||
            e.note.length > 500 ||
            e.taxCents < 0 || e.taxCents > 1000000000000 || (!e.isIncome && e.taxCents != 0) ||
            (e.isIncome && e.taxCents > e.amountCents) ||
            e.updatedAt < 0 || !isValidEntryDate(e.date) || !safeBillName) throw bad;
        entries.add(e);
      }

      final dues = <Due>[];
      final dueIds = <String>{};
      for (final row in data['dues'] as List) {
        final map = Map<String, Object?>.from(row as Map);
        if (map['id'] is! String || map['title'] is! String ||
            !validInt(map['amount_cents']) || map['date'] is! String ||
            (map['minimum_cents'] != null && !validInt(map['minimum_cents'])) ||
            !validFlag(map['paid']) || !validFlag(map['deleted']) ||
            !validInt(map['updated_at'])) throw bad;
        final d = Due.fromMap(map);
        if (d.id.trim().isEmpty || d.id.length > 100 || !dueIds.add(d.id) ||
            d.title.trim().isEmpty || d.title.trim().length > 120 ||
            d.amountCents <= 0 || d.amountCents > 1000000000000 ||
            (d.minimumCents != null &&
                (d.minimumCents! < 0 || d.minimumCents! > d.amountCents)) ||
            d.updatedAt < 0 || !isValidEntryDate(map['date'] as String)) throw bad;
        dues.add(d);
      }

      final accounts = rows('financial_accounts');
      final accountIds = <String>{};
      for (final a in accounts) {
        final id = a['id'];
        final type = a['account_type'];
        final original = a['original_amount_cents'];
        final outstanding = a['outstanding_cents'];
        if (id is! String || id.trim().isEmpty || id.length > 100 || !accountIds.add(id) ||
            !{'creditCard', 'loan', 'lease'}.contains(type) ||
            a['name'] is! String || (a['name'] as String).trim().isEmpty || (a['name'] as String).length > 120 ||
            a['provider'] is! String || (a['provider'] as String).length > 120 ||
            original is! int || original <= 0 || original > 1000000000000 ||
            outstanding is! int || outstanding < 0 || outstanding > 1000000000000 ||
            !validFlag(a['active']) || !validInt(a['updated_at']) ||
            a['start_date'] is! String ||
            !isValidEntryDate(a['start_date'] as String) ||
            (a['end_date'] != null &&
                (a['end_date'] is! String || !isValidEntryDate(a['end_date'] as String)))) throw bad;
        if (type == 'creditCard') {
          if (a['credit_limit_cents'] is! int ||
              (a['credit_limit_cents'] as int) < outstanding ||
              a['statement_day'] is! int || (a['statement_day'] as int) < 1 ||
              (a['statement_day'] as int) > 31 ||
              a['due_day'] is! int || (a['due_day'] as int) < 1 ||
              (a['due_day'] as int) > 31) throw bad;
        } else if (outstanding > original) {
          throw bad;
        }
        for (final key in ['monthly_payment_cents', 'interest_rate_bps']) {
          if (a[key] != null && (a[key] is! int || (a[key] as int) < 0)) throw bad;
        }
      }

      final payments = rows('account_payments');
      final paymentIds = <String>{};
      for (final p in payments) {
        if (p['id'] is! String || (p['id'] as String).trim().isEmpty ||
            !paymentIds.add(p['id'] as String) ||
            p['account_id'] is! String || !accountIds.contains(p['account_id']) ||
            p['amount_cents'] is! int || (p['amount_cents'] as int) <= 0 || (p['amount_cents'] as int) > 1000000000000 ||
            p['payment_date'] is! String ||
            !isValidEntryDate(p['payment_date'] as String) ||
            p['reference'] is! String || p['note'] is! String ||
            !validInt(p['updated_at'])) throw bad;
      }

      final recurring = rows('recurring_bills');
      final recurringIds = <String>{};
      for (final r in recurring) {
        if (r['id'] is! String || (r['id'] as String).trim().isEmpty ||
            !recurringIds.add(r['id'] as String) ||
            r['title'] is! String || (r['title'] as String).trim().isEmpty ||
            r['amount_cents'] is! int || (r['amount_cents'] as int) <= 0 || (r['amount_cents'] as int) > 1000000000000 ||
            r['due_day'] is! int || (r['due_day'] as int) < 1 ||
            (r['due_day'] as int) > 31 ||
            (r['minimum_cents'] != null &&
                (r['minimum_cents'] is! int || (r['minimum_cents'] as int) < 0 ||
                    (r['minimum_cents'] as int) > (r['amount_cents'] as int))) ||
            r['next_due_date'] is! String ||
            !isValidEntryDate(r['next_due_date'] as String) ||
            !validFlag(r['active']) || !validInt(r['updated_at'])) throw bad;
      }

      final budgets = rows('monthly_budgets');
      final budgetKeys = <String>{};
      for (final budget in budgets) {
        final month = budget['month'];
        final category = budget['category'];
        final amount = budget['amount_cents'];
        if (month is! String ||
            !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
            category is! String || category.trim().isEmpty ||
            category.length > 80 || amount is! int || amount <= 0 || amount > 1000000000000 ||
            !validInt(budget['updated_at']) || (budget['updated_at'] as int) < 0 ||
            !budgetKeys.add('$month|$category')) throw bad;
      }

      return Backup(entries, dues,
        financialAccounts: accounts,
        accountPayments: payments,
        recurringBills: recurring,
        monthlyBudgets: budgets);
    } on TypeError {
      throw bad;
    } on FormatException {
      rethrow;
    } on ArgumentError {
      throw bad;
    }
  }
}
).hasMatch(id) || !accountIds.add(id) ||
            !{'creditCard', 'loan', 'lease'}.contains(type) ||
            a['name'] is! String || (a['name'] as String).trim().isEmpty ||
            a['provider'] is! String || original is! int || original <= 0 ||
            outstanding is! int || outstanding < 0 ||
            !validFlag(a['active']) || !validInt(a['updated_at']) ||
            a['start_date'] is! String ||
            !isValidEntryDate(a['start_date'] as String) ||
            (a['end_date'] != null &&
                (a['end_date'] is! String || !isValidEntryDate(a['end_date'] as String)))) throw bad;
        if (type == 'creditCard') {
          if (a['credit_limit_cents'] is! int ||
              (a['credit_limit_cents'] as int) < outstanding ||
              a['statement_day'] is! int || (a['statement_day'] as int) < 1 ||
              (a['statement_day'] as int) > 31 ||
              a['due_day'] is! int || (a['due_day'] as int) < 1 ||
              (a['due_day'] as int) > 31) throw bad;
        } else if (outstanding > original) {
          throw bad;
        }
        for (final key in ['monthly_payment_cents', 'interest_rate_bps']) {
          if (a[key] != null && (a[key] is! int || (a[key] as int) < 0)) throw bad;
        }
      }

      final payments = rows('account_payments');
      final paymentIds = <String>{};
      for (final p in payments) {
        if (p['id'] is! String || (p['id'] as String).trim().isEmpty ||
            !paymentIds.add(p['id'] as String) ||
            p['account_id'] is! String || !accountIds.contains(p['account_id']) ||
            p['amount_cents'] is! int || (p['amount_cents'] as int) <= 0 ||
            p['payment_date'] is! String ||
            !isValidEntryDate(p['payment_date'] as String) ||
            p['reference'] is! String || p['note'] is! String ||
            !validInt(p['updated_at'])) throw bad;
      }

      final recurring = rows('recurring_bills');
      final recurringIds = <String>{};
      for (final r in recurring) {
        if (r['id'] is! String || (r['id'] as String).trim().isEmpty ||
            !recurringIds.add(r['id'] as String) ||
            r['title'] is! String || (r['title'] as String).trim().isEmpty ||
            r['amount_cents'] is! int || (r['amount_cents'] as int) <= 0 ||
            r['due_day'] is! int || (r['due_day'] as int) < 1 ||
            (r['due_day'] as int) > 31 ||
            (r['minimum_cents'] != null &&
                (r['minimum_cents'] is! int || (r['minimum_cents'] as int) < 0 ||
                    (r['minimum_cents'] as int) > (r['amount_cents'] as int))) ||
            r['next_due_date'] is! String ||
            !isValidEntryDate(r['next_due_date'] as String) ||
            !validFlag(r['active']) || !validInt(r['updated_at'])) throw bad;
      }

      final budgets = rows('monthly_budgets');
      final budgetKeys = <String>{};
      for (final budget in budgets) {
        final month = budget['month'];
        final category = budget['category'];
        final amount = budget['amount_cents'];
        if (month is! String ||
            !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
            category is! String || category.trim().isEmpty ||
            category.length > 80 || amount is! int || amount <= 0 ||
            !validInt(budget['updated_at']) || (budget['updated_at'] as int) < 0 ||
            !budgetKeys.add('$month|$category')) throw bad;
      }

      return Backup(entries, dues,
        financialAccounts: accounts,
        accountPayments: payments,
        recurringBills: recurring,
        monthlyBudgets: budgets);
    } on TypeError {
      throw bad;
    } on FormatException {
      rethrow;
    } on ArgumentError {
      throw bad;
    }
  }
}
