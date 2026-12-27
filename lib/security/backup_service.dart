import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../due.dart';
import '../entry.dart';
import '../store.dart';
import 'encrypted_backup_package.dart';

class BackupCandidate {
  const BackupCandidate({
    required this.payload,
    required this.recordCount,
    required this.attachmentCount,
    required this.exportedAt,
  });

  final Uint8List payload;
  final int recordCount;
  final int attachmentCount;
  final DateTime exportedAt;
}

/// Coordinates encrypted package creation, Android's document picker and
/// validated restore. No backup bytes are sent to a server.
class BackupService {
  static const MethodChannel _documents = MethodChannel('finance/backup');
  static const MethodChannel _reminders = MethodChannel('finance/reminders');

  Future<bool> createBackup(Store store, String passphrase) async {
    final payload = await store.createRecoveryPayload();
    final encrypted = await EncryptedBackupPackage.encrypt(
      payload: payload,
      passphrase: passphrase,
    );
    final stamp = DateTime.now().toUtc().toIso8601String()
        .replaceAll(':', '-').replaceAll('.', '-');
    final result = await _documents.invokeMapMethod<String, dynamic>(
      'saveBackup',
      {
        'bytes': Uint8List.fromList(encrypted),
        'fileName': 'FinanceApp-' + stamp + '.fnbk',
      },
    );
    return result != null;
  }

  Future<BackupCandidate?> selectAndDecrypt(String passphrase) async {
    final bytes = await _documents.invokeMethod<Uint8List>('openBackup');
    if (bytes == null) return null;
    final payload = await EncryptedBackupPackage.decrypt(
      packageBytes: bytes,
      passphrase: passphrase,
    );
    final decoded = jsonDecode(utf8.decode(payload));
    if (decoded is! Map ||
        decoded['app'] != 'finance_app' ||
        decoded['tables'] is! Map ||
        decoded['attachments'] is! List ||
        decoded['exported_at'] is! int) {
      throw const FormatException('The decrypted file is not a valid finance-app recovery payload.');
    }
    final tables = Map<String, dynamic>.from(decoded['tables'] as Map);
    var recordCount = 0;
    for (final value in tables.values) {
      if (value is! List) {
        throw const FormatException('The backup contains an invalid table inventory.');
      }
      recordCount += value.length;
    }
    return BackupCandidate(
      payload: Uint8List.fromList(payload),
      recordCount: recordCount,
      attachmentCount: (decoded['attachments'] as List).length,
      exportedAt: DateTime.fromMillisecondsSinceEpoch(
        decoded['exported_at'] as int,
        isUtc: true,
      ),
    );
  }

  Future<int> restore(Store store, BackupCandidate candidate) async {
    final previousDues = await store.unpaidDues();
    final restoredRows = await store.restoreRecoveryPayload(candidate.payload);

    for (final due in previousDues) {
      try {
        await _reminders.invokeMethod<void>('cancel', {'id': due.id});
      } catch (_) {}
    }

    try {
      final permission = await _reminders.invokeMethod<bool>('requestPermission') ?? false;
      if (permission) {
        final now = DateTime.now();
        final restoredDues = await store.unpaidDues();
        for (final due in restoredDues) {
          final reminderAt = dueReminderTime(due);
          if (!reminderAt.isAfter(now)) continue;
          await _reminders.invokeMethod<void>('schedule', {
            'id': due.id,
            'title': 'Payment due tomorrow',
            'body': due.title + ' • LKR ' + formatCents(due.amountCents),
            'millis': reminderAt.millisecondsSinceEpoch,
          });
        }
      }
    } catch (_) {
      // Restore success must not be reversed because notification permission
      // or WorkManager scheduling is unavailable on this device.
    }
    return restoredRows;
  }
}
