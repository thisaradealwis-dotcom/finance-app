import '../../bills/models/due.dart';
import '../../records/models/entry.dart';

/// One line of a bank or card statement.
class StatementLine {
  StatementLine(this.date, this.description, this.cents, this.moneyIn, [this.ref = '']);

  /// YYYY-MM-DD, the day the payment was made.
  final String date;
  final String description;
  final int cents;

  /// Money coming into the account, or a credit on a card.
  final bool moneyIn;

  /// The bank's reference, empty if the statement has none.
  final String ref;
}

class Statement {
  Statement(this.account, this.isCard, this.lines, this.opening, this.closing, [this.due]);

  final String account;
  final bool isCard;
  final List<StatementLine> lines;
  final int? opening;
  final int? closing;

  /// What a card statement asks to be paid.
  final Due? due;

  /// True only if the lines add up to the statement's own balances. If not,
  /// a line was missed or misread and nothing may be recorded by itself.
  bool get balanced {
    if (lines.isEmpty || opening == null || closing == null) return false;
    var total = opening!;
    for (final l in lines) {
      // A card balance is money owed, so purchases raise it.
      total += (l.moneyIn != isCard) ? l.cents : -l.cents;
    }
    return total == closing;
  }
}

const _a = r'(\d[\d,]*\.\d{2})';
const _months = {
  'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'May': 5, 'Jun': 6,
  'Jul': 7, 'Aug': 8, 'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12,
};

/// Reads the text of a supported statement, or null if the layout is unknown.
Statement? parseStatement(String text) {
  final lines = text
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').replaceAll(' ,', ',').trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (text.contains('SAMPATH CREDIT CARD')) return _sampath(lines);
  if (text.contains('COMBANK MAX LOYALTY')) return _combank(lines);
  if (text.contains('HATTON NATIONAL BANK') && text.contains('Card Number')) {
    return _hnbCard(lines);
  }
  if (text.contains('Consolidated Monthly Statement')) return _nationsTrust(lines);
  if (text.contains('www.frimi.lk')) return _frimi(lines);
  return null;
}

String _iso(int year, int month, int day) => formatDate(DateTime(year, month, day));

/// Keeps only the last four digits of long numbers.
String _tidy(String s) => s
    .replaceAllMapped(RegExp(r'\d{6,}'), (m) => 'x${m[0]!.substring(m[0]!.length - 4)}')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Due? _cardDue(String card, int? total, String? date, int? minimum) {
  if (total == null || total <= 0 || date == null) return null;
  return Due(
    id: 'due-$card-$date',
    title: card,
    amountCents: total,
    date: DateTime.parse(date),
    minimumCents: minimum != null && minimum <= total ? minimum : null,
    updatedAt: DateTime.now().millisecondsSinceEpoch,
  );
}

Statement _sampath(List<String> lines) {
  final tx = RegExp('^\\d\\d/\\d\\d/\\d\\d (\\d\\d)/(\\d\\d)/(\\d\\d) (.+?) $_a ?(CR)?\$');
  final summary = RegExp('^Page \\d+ of \\d+ $_a $_a $_a $_a\$');
  final dueLine = RegExp('(\\d\\d)/(\\d\\d)/\\d{4} $_a (\\d\\d)/(\\d\\d)/(\\d{4}) $_a\$');
  final found = <StatementLine>[];
  int? opening, closing;
  Due? due;
  for (final l in lines) {
    final t = tx.firstMatch(l);
    if (t != null) {
      final cents = parseCents(t[5]!);
      if (cents != null && cents > 0) {
        found.add(StatementLine(
            _iso(2000 + int.parse(t[3]!), int.parse(t[2]!), int.parse(t[1]!)),
            _tidy(t[4]!), cents, t[6] != null));
      }
    }
    final s = summary.firstMatch(l);
    if (s != null) {
      opening = parseCents(s[1]!);
      closing = parseCents(s[4]!);
    }
    final d = dueLine.firstMatch(l);
    if (d != null) {
      due = _cardDue('Sampath card', parseCents(d[3]!),
          _iso(int.parse(d[6]!), int.parse(d[5]!), int.parse(d[4]!)), parseCents(d[7]!));
    }
  }
  return Statement('Sampath card', true, found, opening, closing, due);
}

Statement _combank(List<String> lines) {
  final tx = RegExp('^\\d\\d/\\d\\d (\\d\\d)/(\\d\\d) (.+?) $_a( CR)?(?: $_a)?\$');
  final dateAtEnd = RegExp(r'(\d\d)/(\d\d)/(\d\d)$');
  final onlyAmount = RegExp('^$_a\$');
  final onlyDate = RegExp(r'^(\d\d)/(\d\d)/(\d\d)$');
  int? year, month, opening, closing, minimum;
  String? dueDate;
  final found = <StatementLine>[];
  for (final l in lines) {
    if (year == null) {
      final d = dateAtEnd.firstMatch(l);
      if (d != null) {
        year = 2000 + int.parse(d[3]!);
        month = int.parse(d[2]!);
      }
      continue;
    }
    final o = RegExp('OPENING BALANCE $_a').firstMatch(l);
    if (o != null) opening = parseCents(o[1]!);
    final amount = onlyAmount.firstMatch(l);
    if (amount != null && dueDate == null) {
      if (closing == null) {
        closing = parseCents(amount[1]!);
      } else {
        minimum = parseCents(amount[1]!);
      }
    }
    final d = onlyDate.firstMatch(l);
    if (d != null && dueDate == null) {
      dueDate = _iso(2000 + int.parse(d[3]!), int.parse(d[2]!), int.parse(d[1]!));
    }
    final t = tx.firstMatch(l);
    if (t != null) {
      final m = int.parse(t[2]!);
      final cents = parseCents(t[4]!);
      if (cents != null && cents > 0) {
        found.add(StatementLine(_iso(m > month! ? year - 1 : year, m, int.parse(t[1]!)),
            _tidy(t[3]!), cents, t[5] != null));
      }
    }
  }
  return Statement('ComBank card', true, found, opening, closing,
      _cardDue('ComBank card', closing, dueDate, minimum));
}

Statement _hnbCard(List<String> lines) {
  final start = RegExp(r'^\d\d/\d\d/\d{4} (\d\d)/(\d\d)/(\d{4}) (.*)$');
  final tail = RegExp('^(.*?) ?(CR)? ?((?:$_a ?)+)(CR)?\$');
  final amountOnly = RegExp('^$_a( ?CR)?\$');
  final dueLine = RegExp('(\\d{1,2}) (${_months.keys.join('|')}) (\\d{4}) $_a $_a');
  final found = <StatementLine>[];
  int? opening, closing;
  Due? due;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (opening == null) {
      final o = RegExp('^Opening Balance $_a').firstMatch(l);
      if (o != null) opening = parseCents(o[1]!);
    }
    final d = dueLine.firstMatch(l);
    if (d != null) {
      closing = parseCents(d[5]!);
      due = _cardDue('HNB card', closing,
          _iso(int.parse(d[3]!), _months[d[2]]!, int.parse(d[1]!)), parseCents(d[4]!));
    }
    final t = start.firstMatch(l);
    if (t == null) continue;
    var description = t[4]!;
    int? cents;
    var credit = false;
    final same = tail.firstMatch(description);
    if (same != null) {
      description = same[1]!;
      cents = parseCents(same[3]!.trim().split(' ').last);
      credit = same[2] != null || same[5] != null;
    } else {
      // The amount is sometimes printed on a following line.
      for (var j = i + 1; j < lines.length && j <= i + 3; j++) {
        if (start.hasMatch(lines[j])) break;
        final next = amountOnly.firstMatch(lines[j]);
        if (next != null) {
          cents = parseCents(next[1]!);
          credit = next[2] != null;
          break;
        }
      }
    }
    if (cents == null || cents <= 0) continue;
    found.add(StatementLine(_iso(int.parse(t[3]!), int.parse(t[2]!), int.parse(t[1]!)),
        _tidy(description), cents, credit));
  }
  return Statement('HNB card', true, found, opening, closing, due);
}

/// Extra description text printed under a line. Account numbers are left out.
String _more(List<String> lines, int i) {
  if (i + 1 >= lines.length) return '';
  final next = lines[i + 1];
  final plain = RegExp(r'[A-Za-z]{2}').hasMatch(next) &&
      next.length < 40 &&
      !RegExp(r'^\d\d-|^www|^--|^Total|^This|^\+').hasMatch(next);
  return plain ? ' $next' : '';
}

Statement _frimi(List<String> lines) {
  const date = r'(\d\d)-([A-Z][a-z]{2})-(\d{4})';
  final tx = RegExp('^\\d\\d-[A-Z][a-z]{2}-\\d{4} $date (.*?) (S\\d+) $_a $_a $_a\$');
  final found = <StatementLine>[];
  int? opening, closing;
  for (var i = 0; i < lines.length; i++) {
    final b = RegExp('B/F Balance $_a').firstMatch(lines[i]);
    if (b != null) {
      opening = parseCents(b[1]!);
      closing = opening;
    }
    final t = tx.firstMatch(lines[i]);
    if (t == null) continue;
    final debit = parseCents(t[6]!) ?? 0;
    final credit = parseCents(t[7]!) ?? 0;
    closing = parseCents(t[8]!);
    final cents = debit > 0 ? debit : credit;
    if (cents <= 0) continue;
    found.add(StatementLine(_iso(int.parse(t[3]!), _months[t[2]]!, int.parse(t[1]!)),
        _tidy('${t[4]}${_more(lines, i)}'), cents, credit > 0, t[5]!));
  }
  return Statement('FriMi account', false, found, opening, closing);
}

Statement _nationsTrust(List<String> lines) {
  final period = RegExp(r'Statement Period: \d\d-\d\d-\d{4} to \d\d-(\d\d)-(\d{4})');
  final tx =
      RegExp('^\\d\\d-[A-Z][a-z]{2} (\\d\\d)-([A-Z][a-z]{2}) (.*?) ?(S\\d+) $_a $_a\$');
  int? endMonth, endYear, opening, balance;
  final found = <StatementLine>[];
  for (var i = 0; i < lines.length; i++) {
    final p = period.firstMatch(lines[i]);
    if (p != null) {
      endMonth = int.parse(p[1]!);
      endYear = int.parse(p[2]!);
    }
    final b = RegExp('^B/F $_a\$').firstMatch(lines[i]);
    if (b != null) {
      opening = parseCents(b[1]!);
      balance = opening;
    }
    final t = tx.firstMatch(lines[i]);
    if (t == null || balance == null || endYear == null) continue;
    final cents = parseCents(t[5]!);
    final after = parseCents(t[6]!);
    // One amount column: the running balance says which way the money went.
    if (cents == null || cents <= 0 || after == null || (after - balance).abs() != cents) {
      continue;
    }
    final month = _months[t[2]]!;
    found.add(StatementLine(
        _iso(month > endMonth! + 1 ? endYear - 1 : endYear, month, int.parse(t[1]!)),
        _tidy('${t[3]}${_more(lines, i)}'), cents, after > balance, t[4]!));
    balance = after;
  }
  final account = lines.any((l) => l.contains('Savings - FRIMI'))
      ? 'FriMi account'
      : 'Nations Trust account';
  return Statement(account, false, found, opening, balance);
}
