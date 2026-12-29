import 'package:flutter/services.dart';

class InsufficientStorageException implements Exception {
  const InsufficientStorageException({
    required this.requiredBytes,
    required this.availableBytes,
  });

  final int requiredBytes;
  final int availableBytes;

  int get requiredMegabytes => (requiredBytes + 1048575) ~/ 1048576;

  String get userMessage =>
      'Not enough free storage to safely encrypt your existing database. '
      'Free at least $requiredMegabytes MB and try again. '
      'Your original financial data has not been changed.';

  @override
  String toString() => userMessage;
}

class DatabaseStorage {
  DatabaseStorage._();

  static const MethodChannel _channel = MethodChannel('finance/storage');

  static Future<int> availableBytes() async {
    final bytes = await _channel.invokeMethod<int>('availableBytes');
    if (bytes == null || bytes < 0) {
      throw StateError('Available device storage could not be verified.');
    }
    return bytes;
  }
}
