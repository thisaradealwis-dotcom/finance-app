import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

/// Small settings files kept beside the database. The backup carries them.
const sendersFile = 'email_senders.json';
const taxInputsFile = 'tax_inputs.json';
const skippedBillsFile = 'bills_skipped.json';
const homeCardsFile = 'home_cards.json';
const goalsFile = 'goals.json';
const smsConsentFile = 'sms_consent.json';
const appFiles = [sendersFile, taxInputsFile, skippedBillsFile, homeCardsFile, goalsFile, smsConsentFile];

Future<File> _file(String name) async => File(p.join(await getDatabasesPath(), name));

/// The text of a settings file, or null. Also null with no phone underneath.
Future<String?> readAppFile(String name) async {
  try {
    final file = await _file(name);
    return await file.exists() ? await file.readAsString() : null;
  } catch (_) {
    return null;
  }
}

Future<void> writeAppFile(String name, String text) async {
  try {
    final file = await _file(name);
    final temporary = File('${file.path}.new');
    await temporary.writeAsString(text, flush: true);
    await temporary.rename(file.path);
  } catch (_) {
    // Losing a saved form is better than stopping the screen.
  }
}

Future<Map<String, Object?>> readAppJson(String name) async {
  try {
    return Map<String, Object?>.from(jsonDecode(await readAppFile(name) ?? '{}') as Map);
  } catch (_) {
    return {};
  }
}

Future<void> writeAppJson(String name, Map<String, Object?> value) =>
    writeAppFile(name, jsonEncode(value));

/// Every settings file that exists, by name.
Future<Map<String, String>> readAppFiles() async => {
      for (final name in appFiles)
        if (await readAppFile(name) case final String text) name: text
    };

/// Puts back settings from a backup. What is already on this phone wins.
Future<void> restoreAppFiles(Map<String, String> files) async {
  for (final entry in files.entries) {
    if (!appFiles.contains(entry.key) || await readAppFile(entry.key) != null) continue;
    await writeAppFile(entry.key, entry.value);
  }
}
