# UI/UX interaction engineering

This document records the UI/UX changes made on the encrypted integration branch. It is an implementation record, not a release acceptance claim.

## Implemented

- Shared `PressableSurface` starts visual compression on pointer-down, returns on pointer-up/cancel, and uses a damped spring. It does not own scrolling or drag gestures. Reduced-motion settings disable the spring motion.
- Shared layout-stable shimmer placeholder, with a static placeholder when reduced motion is enabled.
- Main navigation uses an `IndexedStack` so switching tabs preserves each tab's widget state and scroll position.
- Navigation changes and important quick actions use light selection haptics.
- Home dashboard has thumb-friendly Add, Bills, Statement and SMS shortcuts.
- Home monthly data is cached in memory per month. Revisit shows cached content immediately and refreshes the local database without clearing the visible data.
- Transactions keep loaded records visible during refresh. First load uses layout-matched placeholders.
- Report and Advisor initial loading use skeleton layouts. Advisor refresh keeps the last analysis visible until the refreshed result is ready.
- Transaction delete is guarded against duplicate execution and optimistically removes the row; a failed encrypted-store operation restores it at its prior position and offers a retry.
- Advisor includes guided question shortcuts. The deterministic local engine remains responsible for financial amounts and calculations; on-device model use is limited to classifying unsupported question wording.
- Appearance can be selected in More → Settings & security as System, Light or Dark. The selection is stored as authenticated ciphertext through the existing SQLCipher-derived private-settings key; no database schema change is required. Common icon buttons have 48 dp minimum hit targets; primary buttons retain padded targets.
- Advisor income and expense figures use high-contrast semantic colours in both themes; negative net cash flow uses the theme error colour.
- Dashboard labels net recorded cash flow rather than implying a bank account balance. Reports already distinguish recorded cash flow from bank-verified balances.
- Android `FLAG_SECURE` already protects financial screens from screenshots, recordings and task previews; no change to that security boundary was required.

## Engineering constraints retained

- Native Flutter scroll physics remain in use; no custom timer-based scrolling or JavaScript gesture interception was added.
- Financial writes remain database-first. The UI does not show a transaction as saved before the encrypted local store confirms the operation.
- No financial data is sent to cloud AI or a company server.
- No database schema, encryption format, signing key, release or deployment changes were made.

## Remaining validation / limitations

- Run formatter, analyzer, complete Dart tests and Android emulator workflows on this branch.
- Validate dark-theme contrast on every feature screen; some older screens may still contain fixed light-theme colours.
- Validate touch cancellation, haptic behaviour and text scaling on physical Android devices.
- Native platform navigation transitions and modal transitions remain Flutter/Material platform transitions; this change does not replace every route or sheet with a custom spring-driven gesture controller.
- Cached dashboard data is in-memory only. A process restart still performs the initial encrypted local read.
- Skeletons are used for key dashboard, transaction, report and Advisor views; not yet every screen.
- Optimistic behaviour is deliberately limited to operations where the encrypted store has confirmed success. More complex multi-step operations require their own rollback design before being made optimistic.
- Re-run the complete test suite and verify the new persisted theme control after process restart and app relaunch. Audit fixed colours in older feature screens for contrast in both themes.
