# Fast UI/UX device acceptance run

Use synthetic test records only. Do not use real financial data until the encryption, legacy migration and encrypted restore gates are cleared.

## 10-minute physical-device pass

Run on the Android 11 target first, then repeat the core navigation checks on a newer supported Android device.

1. **Display and navigation**
   - Open Home, Activity, Messages, Reports and More; switch between all five tabs.
   - Confirm the selected tab stays selected and returning to a tab preserves its current screen state.
   - Rotate only if the app supports rotation; otherwise confirm the portrait layout remains stable.
2. **Font scaling**
   - Android Settings → Display → Font size; set one step larger, then the largest comfortable setting.
   - Reopen the app and check Home totals, transaction rows, Advisor cards, and primary buttons for clipping or horizontal overflow.
   - Restore the original font size after testing.
3. **TalkBack / accessibility**
   - Enable TalkBack temporarily.
   - Swipe through the bottom navigation and screen actions. Confirm each destination and icon-only action announces a meaningful name.
   - Confirm the selected navigation destination is announced as selected.
   - Disable TalkBack after the check.
4. **Core workflow**
   - Add one synthetic income and one synthetic expense.
   - Search for one transaction, apply a filter, then clear both.
   - Add one synthetic bill and one financial account; verify amounts and dates are readable.
   - Open SMS review and statement reconciliation. Confirm both explain that records are only added after user review/confirmation.
5. **Financial Advisor**
   - Open with insufficient history and confirm it explains the limitation instead of implying a forecast.
   - Ask a short offline question; confirm the response is labelled and the screen remains usable when no optional model is available.
   - Check recurring payments/transfers are presented as candidates, not confirmed facts.
6. **Language and values**
   - Use synthetic merchant labels containing Sinhala and Tamil characters.
   - Check mixed English/Sinhala text wraps without clipping.
   - Check small, large and negative LKR values.
7. **Privacy presentation**
   - Background the app and inspect the recent-apps preview.
   - Confirm no transaction values or personal notes are visible.
   - Do not capture or share screenshots containing real financial data.

## Record results

For each item record Pass / Fail / Not tested, device model, Android version and font scale. For a failure, record the screen and steps to reproduce; redact all merchant names, amounts, account identifiers and message contents.

## Exit criteria

- No clipped labels, overlapping controls, unusable keyboard layouts or horizontal overflow.
- TalkBack announces navigation destinations and icon-only actions meaningfully.
- Empty, loading, no-results and error states are understandable.
- No real financial data appears in recent-app previews.
- Any failure is fixed and rechecked before Product Owner acceptance.

This run is a manual physical-device check. Emulator CI cannot replace it.


## Current integration note — 30 Dec 2026

This checklist is now intended to run against the encrypted SQLCipher build (PR #31), the on-device Advisor and Financial Intelligence stack. Background SMS scanning remains disabled; use the foreground manual review flow. Physical-device validation is still required before production use.
