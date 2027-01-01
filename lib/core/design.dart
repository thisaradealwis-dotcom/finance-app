import 'package:flutter/material.dart';

import 'entry.dart';

/// One look for the whole app, light and dark.
///
/// The status colours are middle tones, readable on both backgrounds. Red is
/// kept for delete and errors; spending is amber.
const brand = Color(0xFF087F8C);
const mutedTone = Color(0xFF6B7C93);

Color mutedToneFor(BuildContext context) => Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFB5C3CE)
    : const Color(0xFF58697D);

Color incomeToneFor(BuildContext context) => Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFA8E0C3)
    : const Color(0xFF1D704C);

Color spendToneFor(BuildContext context) => Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFF1C27A)
    : const Color(0xFF80500B);
const incomeTone = Color(0xFF2E9E6B);
const spendTone = Color(0xFFB57A24);

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: brand, brightness: brightness);
  // Greys carry a little of the brand's teal, never flat grey or pure black.
  final canvas = dark ? const Color(0xFF0F171B) : const Color(0xFFF4F7F8);
  final surface = dark ? const Color(0xFF172227) : const Color(0xFFFEFFFF);
  final line = dark ? const Color(0xFF26363D) : const Color(0xFFE2EAEC);
  final ink = dark ? const Color(0xFFE3ECEE) : const Color(0xFF172B35);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme.copyWith(surface: canvas, onSurface: ink));

  // Digits of equal width, so amounts in a list line up.
  TextStyle? digits(TextStyle? style) =>
      style?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  final t = base.textTheme.apply(bodyColor: ink, displayColor: ink);
  final text = t.copyWith(
    bodyLarge: digits(t.bodyLarge),
    bodyMedium: digits(t.bodyMedium),
    bodySmall: digits(t.bodySmall),
    titleLarge: digits(t.titleLarge),
    titleMedium: digits(t.titleMedium),
    headlineSmall: digits(t.headlineSmall),
  );

  OutlineInputBorder field(Color color, [double width = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color, width: width));
  final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));

  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: canvas,
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(color: ink, fontSize: 21, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      // Continuous corners need a larger number for the same roundness.
      shape: ContinuousRectangleBorder(
        borderRadius: BorderRadius.circular(34),
        side: BorderSide(color: line),
      ),
    ),
    dividerTheme: DividerThemeData(color: line, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      // The label stays above the box, so it is never only a placeholder.
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      border: field(line),
      enabledBorder: field(line),
      focusedBorder: field(scheme.primary, 1.5),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: rounded,
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48), shape: rounded),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    listTileTheme: const ListTileThemeData(minVerticalPadding: 10),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: surface),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: rounded),
  );
}

/// A large amount with a small "LKR" on the same baseline. It shrinks rather
/// than wraps or cuts off digits.
class Money extends StatelessWidget {
  const Money(this.cents, {super.key, this.size = 30, this.color});
  final int cents;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: 'LKR ', style: TextStyle(fontSize: size * 0.55, fontWeight: FontWeight.w500)),
            TextSpan(text: formatCents(cents), style: TextStyle(fontSize: size, fontWeight: FontWeight.w700)),
          ]),
          maxLines: 1,
          softWrap: false,
          style: TextStyle(color: color, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      );
}

/// An amount at the end of a list row, on one line, with its sign.
class RowAmount extends StatelessWidget {
  const RowAmount(this.entry, {super.key});
  final Entry entry;

  @override
  Widget build(BuildContext context) => Text(
        '${entry.isIncome ? '+' : '−'} ${formatCents(entry.amountCents)}',
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          color: entry.isIncome ? incomeToneFor(context) : spendToneFor(context),
          fontWeight: FontWeight.w700,
          fontSize: 14,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
}

/// A heading with more room above than below, so it stays with its group.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
        child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );
}

/// What an empty screen is for, and the one thing to do next.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String title;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                  color: const Color(0x1F087F8C), borderRadius: BorderRadius.circular(18)),
              child: Icon(icon, color: brand, size: 28),
            ),
            const SizedBox(height: 16),
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(message, style: TextStyle(color: mutedToneFor(context), height: 1.45)),
            if (action != null) ...[
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: onAction, child: Text(action!)),
              ),
            ],
          ],
        ),
      );
}
