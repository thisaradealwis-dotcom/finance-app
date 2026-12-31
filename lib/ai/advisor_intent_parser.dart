/// Parses the constrained, on-device Advisor intent response.
///
/// This class never receives financial records. It only sees the user's
/// question and a model response containing one allowlisted intent.
class AdvisorIntentParser {
  const AdvisorIntentParser();

  static const allowedIntents = <String>{
    'overdue',
    'upcoming_bills',
    'transfers',
    'recurring',
    'unusual',
    'debt',
    'forecast',
    'spending_trend',
    'last_month',
    'this_month',
    'category_spending',
    'largest_category',
    'income',
    'expenses',
    'cashflow',
    'unknown',
  };

  String promptFor(String question) {
    final safeQuestion = question.trim();
    final boundedQuestion = safeQuestion.length > 500
        ? safeQuestion.substring(0, 500)
        : safeQuestion;
    return '''
Classify the user's question for a private personal-finance app.
Do not answer it and do not calculate any financial values.
Return exactly one JSON object with one key named "intent".
Allowed values: ${allowedIntents.join(', ')}.
Use unknown if the question is ambiguous or outside these intents.
Question: $boundedQuestion
''';
  }

  String? parse(String response) {
    final match = RegExp(
      r'"intent"\s*:\s*"([a-z_]+)"',
      caseSensitive: false,
    ).firstMatch(response);
    final value = match?.group(1)?.toLowerCase();
    return value != null && allowedIntents.contains(value) ? value : null;
  }

  String routeQuestion(String? intent, String original) => switch (intent) {
        'overdue' => 'overdue',
        'upcoming_bills' => 'upcoming bills',
        'transfers' => 'transfers',
        'recurring' => 'recurring payments',
        'unusual' => 'unusual transactions',
        'debt' => 'debt',
        'forecast' => 'forecast',
        'spending_trend' => 'spending trend',
        'last_month' => 'last month',
        'this_month' => 'this month',
        'largest_category' => 'largest category',
        'income' => 'income',
        'expenses' => 'expenses',
        'cashflow' => 'cash flow',
        'category_spending' => original,
        _ => original,
      };
}
