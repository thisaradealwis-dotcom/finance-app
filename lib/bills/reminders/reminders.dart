import 'package:flutter/services.dart';

import '../models/due.dart';
import '../../core/store.dart';

const _channel = MethodChannel('finance/reminders');

/// Brings the phone's reminders up to date. A failure here must never stop the
/// records from showing, so it is only reported back.
Future<bool> syncReminders(Store store) async {
  try {
    await _channel.invokeMethod<void>('sync', reminderPlan(await store.unpaidDues()));
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> notificationsAllowed() async {
  try {
    return await _channel.invokeMethod<bool>('allowed') ?? false;
  } on MissingPluginException {
    return true;
  }
}

Future<bool> allowNotifications() async => await _channel.invokeMethod<bool>('allow') == true;

Future<void> testReminder() => _channel.invokeMethod<void>('test');
