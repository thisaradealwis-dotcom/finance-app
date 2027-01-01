import 'package:flutter/services.dart';

const _channel = MethodChannel('finance/files');

/// Saves one zip file holding [text] and the bill photos named in [bills].
/// Returns how many photos went in, or null if the user backed out.
Future<int?> saveBackupFile(
        String name, String text, String billDir, List<String> bills) =>
    _channel.invokeMethod<int>('saveBackup',
        {'name': name, 'text': text, 'billDir': billDir, 'bills': bills});

/// The records text of a backup the user chooses (zip, or an older text file).
/// Photos wait aside until [keepRestoredBills].
Future<String?> openBackupFile() => _channel.invokeMethod<String>('openBackup');

/// Puts the photos of the opened backup with the app's bills.
Future<int> keepRestoredBills(String billDir) async =>
    await _channel.invokeMethod<int>('keepBills', billDir) ?? 0;

/// The text of a file the user chooses, or null if they backed out.
Future<String?> openTextFile() => _channel.invokeMethod<String>('open');

/// When a backup file was last saved, or 0 for never.
Future<int> lastBackupMillis() async {
  try {
    return await _channel.invokeMethod<int>('lastSaved') ?? 0;
  } on MissingPluginException {
    return 0;
  }
}
