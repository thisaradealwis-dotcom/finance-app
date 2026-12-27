import 'package:flutter/services.dart';

const _channel = MethodChannel('finance/files');

/// Lets the user choose where to save [text]. False if they backed out.
Future<bool> saveTextFile(String name, String text) async =>
    await _channel.invokeMethod<bool>('save', {'name': name, 'text': text}) == true;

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
