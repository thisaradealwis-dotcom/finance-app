import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'bill_attachment_cipher.dart';
import 'database_storage.dart';

/// Copy-based migration from the app's legacy plaintext SQLite database.
///
/// The original database is never opened with the production key or modified
/// during export. It is retained until Store.open() has opened and validated
/// the encrypted replacement and persisted the initialized-key marker.
class LegacyDatabaseMigration {
  LegacyDatabaseMigration._();

  static const _sidecars = ['-wal', '-shm', '-journal'];

  static String legacyPath(String databasePath) => '$databasePath.legacy';
  static String _sourcePath(String databasePath) =>
      '$databasePath.migration-source';
  static String _candidatePath(String databasePath) =>
      '$databasePath.migration-encrypted';
  static String _journalPath(String databasePath) =>
      '$databasePath.migration-state.json';

  /// Exports a pending legacy database, or validates an already activated
  /// candidate after a process interruption.
  static Future<void> migrate({
    required String databasePath,
    required String databaseKey,
    required Directory billDirectory,
    Future<int> Function()? availableBytesProvider,
  }) async {
    final main = File(databasePath);
    final legacy = File(legacyPath(databasePath));

    if (await main.exists() && !await _isPlaintextSqlite(main)) {
      // The encrypted candidate may have been activated immediately before a
      // process death. Any remaining main-path sidecars belong to the old
      // plaintext file because the candidate is closed before activation.
      if (await legacy.exists()) {
        await _moveSidecars(databasePath, legacy.path);
      }
      if (await legacy.exists()) {
        try {
          await _validateActivatedCandidate(
            databasePath,
            legacy.path,
            databaseKey,
            billDirectory,
          );
        } catch (_) {
          // A candidate that fails after activation is quarantined. Restore the
          // untouched legacy file and retry migration on the next launch.
          final failed = File('$databasePath.migration-failed');
          await _deleteDatabaseSet(failed.path);
          await main.rename(failed.path);
          await legacy.rename(databasePath);
          await _moveSidecars(legacy.path, databasePath);
          await BillAttachmentCipher.rollbackToLegacyDirectory(billDirectory, databaseKey);
          rethrow;
        }
      } else {
        await _validateEncryptedOnly(
          databasePath,
          databaseKey,
          billDirectory,
        );
      }
      try {
        await BillAttachmentCipher.migrateDirectory(
          directory: billDirectory,
          databaseKey: databaseKey,
        );
      } catch (_) {
        if (await legacy.exists()) {
          await _rollbackActivatedDatabase(databasePath);
        }
        await BillAttachmentCipher.rollbackToLegacyDirectory(billDirectory, databaseKey);
        rethrow;
      }
      return;
    }

    if (!await main.exists() && await legacy.exists()) {
      // Complete a sidecar move interrupted after the main database rename.
      await _moveSidecars(databasePath, legacy.path);
    }

    if (await main.exists() && await legacy.exists()) {
      throw StateError('A previous database migration needs recovery.');
    }

    final source = await main.exists() ? main : legacy;
    if (!await source.exists()) {
      throw StateError('The legacy database is unavailable. No new database was created.');
    }
    if (!await _isPlaintextSqlite(source)) {
      throw StateError('The legacy database format is not recognised.');
    }

    // Refuse to begin if there is not enough room for the staged plaintext
    // copy, encrypted candidate, photo candidate, and a safety reserve.
    await _requireFreeSpace(
      source.path,
      billDirectory,
      availableBytesProvider ?? DatabaseStorage.availableBytes,
    );

    final stagedSource = File(_sourcePath(databasePath));
    final candidate = File(_candidatePath(databasePath));
    await _deleteDatabaseSet(stagedSource.path);
    await _deleteDatabaseSet(candidate.path);
    await _writeJournal(databasePath, 'staging');

    await _copyDatabaseSet(source.path, stagedSource.path);

    Database? sourceDb;
    try {
      // No password is supplied: this opens only the staged plaintext copy.
      sourceDb = await openDatabase(stagedSource.path);
      await _recoverAndCheckpoint(sourceDb);
      await _requireIntegrity(sourceDb);
      final sourceSnapshot = await _snapshot(sourceDb);
      await _validateBillReferences(sourceDb, billDirectory);

      final quotedPath = candidate.path.replaceAll("'", "''");
      final quotedKey = databaseKey.replaceAll("'", "''");
      await sourceDb.execute(
        "ATTACH DATABASE '$quotedPath' AS encrypted KEY '$quotedKey'",
      );
      await sourceDb.rawQuery("SELECT sqlcipher_export('encrypted')");
      await sourceDb.execute('DETACH DATABASE encrypted');
      await sourceDb.close();
      sourceDb = null;

      await _writeJournal(databasePath, 'candidate_exported');
      await _validateCandidate(
        candidate.path,
        databaseKey,
        sourceSnapshot,
        billDirectory,
      );
      await _writeJournal(databasePath, 'candidate_validated');
    } catch (_) {
      if (sourceDb != null) {
        try {
          await sourceDb.close();
        } catch (_) {
          // Preserve the original failure; staged files are disposable.
        }
      }
      await _deleteDatabaseSet(candidate.path);
      rethrow;
    }

    // The candidate has been reopened and validated. Preserve the untouched
    // original and its sidecars before activating the encrypted file.
    if (await main.exists()) {
      if (await legacy.exists()) {
        throw StateError('A legacy retention file already exists.');
      }
      await main.rename(legacy.path);
      await _moveSidecars(databasePath, legacy.path);
    }
    await _writeJournal(databasePath, 'legacy_preserved');

    try {
      await candidate.rename(databasePath);
      await _writeJournal(databasePath, 'encrypted_activated');
    } catch (_) {
      // Roll back only if activation did not complete. The original file and
      // sidecars remain untouched in the retention location.
      if (!await main.exists() && await legacy.exists()) {
        await legacy.rename(databasePath);
        await _moveSidecars(legacy.path, databasePath);
      }
      rethrow;
    }

    try {
      await BillAttachmentCipher.migrateDirectory(
        directory: billDirectory,
        databaseKey: databaseKey,
      );
    } catch (_) {
      await _rollbackActivatedDatabase(databasePath);
      await BillAttachmentCipher.rollbackToLegacyDirectory(billDirectory, databaseKey);
      rethrow;
    }
  }

  static Future<void> _rollbackActivatedDatabase(String databasePath) async {
    final main = File(databasePath);
    final legacy = File(legacyPath(databasePath));
    if (!await main.exists() || !await legacy.exists()) return;
    final failed = File('$databasePath.migration-failed');
    await _deleteDatabaseSet(failed.path);
    await main.rename(failed.path);
    await legacy.rename(databasePath);
    await _moveSidecars(legacy.path, databasePath);
  }

  /// Called only after Store.open() successfully opens the encrypted database
  /// and the native key manager persists the initialized marker.
  static Future<void> cleanupAfterVerifiedOpen(
    String databasePath,
    Directory billDirectory,
    String databaseKey, {
    Database? activeDatabase,
  }) async {
    final legacy = legacyPath(databasePath);
    final legacyPhotos = Directory('${billDirectory.path}.legacy-plaintext');
    final source = File(_sourcePath(databasePath));
    final candidate = File(_candidatePath(databasePath));
    final failed = File('$databasePath.migration-failed');
    // SQLite sidecars can contain plaintext pages even after the main
    // database file has been removed. Treat any retained database-set member
    // as pending cleanup so an interrupted deletion is resumed on next launch.
    final hasRetainedState =
        await _databaseSetExists(legacy) ||
        await legacyPhotos.exists() ||
        await _databaseSetExists(source.path) ||
        await _databaseSetExists(candidate.path) ||
        await _databaseSetExists(failed.path);

    if (hasRetainedState) {
      // Re-validate both encrypted data sets immediately before deleting the
      // only retained plaintext copies. A previous successful open is not
      // enough: the process may have crashed before cleanup completed.
      await BillAttachmentCipher.migrateDirectory(
        directory: billDirectory,
        databaseKey: databaseKey,
      );
      if (await File(legacy).exists()) {
        await _validateActivatedCandidate(
          databasePath,
          legacy,
          databaseKey,
          billDirectory,
          activeDatabase: activeDatabase,
        );
      } else if (await source.exists()) {
        await _validateAgainstPlaintextSource(
          databasePath,
          source.path,
          databaseKey,
          billDirectory,
          activeDatabase: activeDatabase,
        );
      } else {
        await _validateEncryptedOnly(
          databasePath,
          databaseKey,
          billDirectory,
          activeDatabase: activeDatabase,
        );
      }
    }

    await _deleteDatabaseSet(legacy);
    await _deleteDatabaseSet(source.path);
    await _deleteDatabaseSet(candidate.path);
    await _deleteDatabaseSet(failed.path);
    final journal = File(_journalPath(databasePath));
    if (await journal.exists()) await journal.delete();
    final journalTemporary = File('${journal.path}.tmp');
    if (await journalTemporary.exists()) await journalTemporary.delete();
    await BillAttachmentCipher.cleanupLegacyDirectory(billDirectory);
  }

  static Future<void> _validateCandidate(
    String path,
    String key,
    _DatabaseSnapshot expected,
    Directory billDirectory, {
    bool prepareForActivation = true,
    Database? sourceDatabase,
    Database? activeDatabase,
  }) async {
    final ownsDatabase = activeDatabase == null;
    final db = activeDatabase ?? await openDatabase(path, password: key);
    try {
      if (prepareForActivation) {
        await db.execute('PRAGMA user_version = ${expected.userVersion}');
        await db.execute('PRAGMA application_id = ${expected.applicationId}');
      }
      final cipher = await db.rawQuery('PRAGMA cipher_version');
      if (cipher.isEmpty || cipher.first.values.first is! String ||
          (cipher.first.values.first as String).isEmpty) {
        throw StateError('SQLCipher is not active for the migration candidate.');
      }
      await _requireIntegrity(db);
      if (sourceDatabase == null) {
        final actual = await _snapshot(db);
        if (!expected.matches(actual)) {
          throw StateError('The encrypted database did not match the source snapshot.');
        }
      } else {
        await _validatePreservedSource(sourceDatabase, db);
      }
      await _validateBillReferences(db, billDirectory);
      final foreignKeyErrors = await db.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyErrors.isNotEmpty) {
        throw StateError('The encrypted database failed relationship validation.');
      }
      if (prepareForActivation) {
        await db.rawQuery('PRAGMA journal_mode=DELETE');
      }
    } finally {
      if (ownsDatabase) await db.close();
    }
  }

  static Future<void> _validateActivatedCandidate(
    String encryptedPath,
    String legacyPath,
    String key,
    Directory billDirectory, {
    Database? activeDatabase,
  }) =>
      _validateAgainstPlaintextSource(
        encryptedPath,
        legacyPath,
        key,
        billDirectory,
        activeDatabase: activeDatabase,
      );

  static Future<void> _validateAgainstPlaintextSource(
    String encryptedPath,
    String plaintextSourcePath,
    String key,
    Directory billDirectory, {
    Database? activeDatabase,
  }) async {
    // Use a separate verification copy so a crash-recovery source file is
    // never deleted or overwritten before the encrypted candidate is proven.
    final stagedSource = File('$encryptedPath.migration-verify-source');
    await _deleteDatabaseSet(stagedSource.path);
    await _copyDatabaseSet(plaintextSourcePath, stagedSource.path);
    Database? sourceDb;
    try {
      sourceDb = await openDatabase(stagedSource.path);
      await _recoverAndCheckpoint(sourceDb);
      await _requireIntegrity(sourceDb);
      final expected = await _snapshot(sourceDb);
      await _validateBillReferences(sourceDb, billDirectory);
      // The application may have upgraded the encrypted schema after the
      // original copy was activated. Keep the plaintext source open and
      // compare every original column/value while allowing new tables and
      // columns introduced by Store.onUpgrade.
      await _validateCandidate(
        encryptedPath,
        key,
        expected,
        billDirectory,
        prepareForActivation: false,
        sourceDatabase: sourceDb,
        activeDatabase: activeDatabase,
      );
      await sourceDb.close();
      sourceDb = null;
    } finally {
      if (sourceDb != null) await sourceDb.close();
      await _deleteDatabaseSet(stagedSource.path);
    }
  }

  static Future<void> _validateEncryptedOnly(
    String path,
    String key,
    Directory billDirectory, {
    Database? activeDatabase,
  }) async {
    final ownsDatabase = activeDatabase == null;
    final db = activeDatabase ?? await openDatabase(path, password: key);
    try {
      final cipher = await db.rawQuery('PRAGMA cipher_version');
      if (cipher.isEmpty || cipher.first.values.first is! String ||
          (cipher.first.values.first as String).isEmpty) {
        throw StateError('SQLCipher is not active for the migration candidate.');
      }
      await _requireIntegrity(db);
      await _validateBillReferences(db, billDirectory);
      final foreignKeyErrors = await db.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyErrors.isNotEmpty) {
        throw StateError('The encrypted database failed relationship validation.');
      }
    } finally {
      if (ownsDatabase) await db.close();
    }
  }

  static Future<void> _recoverAndCheckpoint(Database db) async {
    final result = await db.rawQuery('PRAGMA integrity_check');
    if (result.length != 1 || result.first.values.first != 'ok') {
      throw StateError('The staged legacy database failed integrity validation.');
    }
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await db.rawQuery('PRAGMA journal_mode=DELETE');
  }

  static Future<void> _requireIntegrity(Database db) async {
    final result = await db.rawQuery('PRAGMA integrity_check');
    if (result.length != 1 || result.first.values.first != 'ok') {
      throw StateError('Database integrity validation failed.');
    }
  }

  static Future<_DatabaseSnapshot> _snapshot(Database db) async {
    final objects = await db.rawQuery(
      "SELECT type, name, tbl_name, sql FROM sqlite_master "
      "WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name",
    );
    final tables = objects
        .where((row) => row['type'] == 'table')
        .map((row) => row['name'] as String)
        .toList();
    final counts = <String, int>{};
    final digests = <String, String>{};
    for (final table in tables) {
      final quoted = _quoteIdentifier(table);
      final rows = await db.rawQuery('SELECT COUNT(*) AS row_count FROM $quoted');
      counts[table] = rows.single['row_count'] as int;
      digests[table] = await _tableDigest(db, table);
    }
    final userVersion = (await db.rawQuery('PRAGMA user_version')).single.values.first as int;
    final applicationId =
        (await db.rawQuery('PRAGMA application_id')).single.values.first as int;
    return _DatabaseSnapshot(objects, counts, digests, userVersion, applicationId);
  }

  static String _quoteIdentifier(String value) =>
      '"${value.replaceAll('"', '""')}"';

  /// Hashes table contents in bounded pages so migration verification does not
  /// load an entire financial table into memory.
  static Future<String> _tableDigest(
    Database db,
    String table, {
    List<String>? columnNames,
  }) async {
    const pageSize = 256;
    final quoted = _quoteIdentifier(table);
    final columns = await db.rawQuery('PRAGMA table_info($quoted)');
    final selectedColumns = columnNames ??
        columns.map((column) => column['name'] as String).toList();
    final selected = selectedColumns.toSet();
    final primaryKey = columns
        .where((column) =>
            (column['pk'] as int? ?? 0) > 0 &&
            selected.contains(column['name'] as String))
        .toList()
      ..sort((a, b) => (a['pk'] as int).compareTo(b['pk'] as int));
    final orderBy = primaryKey.isEmpty
        ? 'rowid'
        : primaryKey
            .map((column) => _quoteIdentifier(column['name'] as String))
            .join(', ');
    final selectList = selectedColumns.map(_quoteIdentifier).join(', ');

    final aggregate = <int>[];
    var offset = 0;
    while (true) {
      final rows = await db.rawQuery(
        'SELECT $selectList FROM $quoted ORDER BY $orderBy LIMIT ? OFFSET ?',
        [pageSize, offset],
      );
      if (rows.isEmpty) break;
      final canonicalRows = rows.map((row) {
        final keys = row.keys.toList()..sort();
        final canonical = <String, Object?>{};
        for (final key in keys) {
          final value = row[key];
          canonical[key] = value is Uint8List ? base64Encode(value) : value;
        }
        return jsonEncode(canonical);
      }).join('\\n');
      final pageHash = await Sha256().hash(utf8.encode(canonicalRows));
      aggregate.addAll(pageHash.bytes);
      offset += rows.length;
    }
    final digest = await Sha256().hash(aggregate);
    return base64Encode(digest.bytes);
  }

  /// Confirms that every table, column and value from the retained legacy
  /// database still exists unchanged in the encrypted database. New tables
  /// and columns are allowed because Store.onUpgrade may have run after the
  /// initial copy was activated.
  static Future<void> _validatePreservedSource(
    Database source,
    Database encrypted,
  ) async {
    final sourceVersion =
        (await source.rawQuery('PRAGMA user_version')).single.values.first as int;
    final encryptedVersion =
        (await encrypted.rawQuery('PRAGMA user_version')).single.values.first as int;
    final sourceApplicationId =
        (await source.rawQuery('PRAGMA application_id')).single.values.first as int;
    final encryptedApplicationId =
        (await encrypted.rawQuery('PRAGMA application_id')).single.values.first as int;
    if (encryptedVersion < sourceVersion ||
        encryptedApplicationId != sourceApplicationId) {
      throw StateError('The encrypted database did not preserve the source version.');
    }

    final sourceObjects = await source.rawQuery(
      "SELECT type, name, tbl_name, sql FROM sqlite_master "
      "WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name",
    );
    final encryptedObjects = await encrypted.rawQuery(
      "SELECT type, name, tbl_name, sql FROM sqlite_master "
      "WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name",
    );
    final encryptedByKey = <String, Map<String, Object?>>{
      for (final object in encryptedObjects)
        '${object['type']}|${object['name']}': object,
    };

    for (final sourceObject in sourceObjects) {
      final type = sourceObject['type'] as String;
      final name = sourceObject['name'] as String;
      final key = '$type|$name';
      final encryptedObject = encryptedByKey[key];
      if (encryptedObject == null ||
          encryptedObject['tbl_name'] != sourceObject['tbl_name']) {
        throw StateError('The encrypted database did not preserve the source schema.');
      }

      if (type != 'table') {
        // Original indexes, triggers and views must remain unchanged. New
        // objects introduced by a schema upgrade are permitted.
        if (encryptedObject['sql'] != sourceObject['sql']) {
          throw StateError('The encrypted database did not preserve the source schema.');
        }
        continue;
      }

      final quoted = _quoteIdentifier(name);
      final sourceColumns = await source.rawQuery('PRAGMA table_info($quoted)');
      final encryptedColumns =
          await encrypted.rawQuery('PRAGMA table_info($quoted)');
      final encryptedColumnsByName = <String, Map<String, Object?>>{
        for (final column in encryptedColumns)
          column['name'] as String: column,
      };
      final sourceColumnNames = <String>[];
      for (final sourceColumn in sourceColumns) {
        final columnName = sourceColumn['name'] as String;
        sourceColumnNames.add(columnName);
        final encryptedColumn = encryptedColumnsByName[columnName];
        if (encryptedColumn == null) {
          throw StateError('The encrypted database did not preserve a source column.');
        }
        for (final field in ['type', 'notnull', 'pk', 'dflt_value']) {
          if (encryptedColumn[field] != sourceColumn[field]) {
            throw StateError('The encrypted database did not preserve a source column.');
          }
        }
      }

      final sourceCount = (await source.rawQuery(
        'SELECT COUNT(*) AS row_count FROM $quoted',
      )).single['row_count'] as int;
      final encryptedCount = (await encrypted.rawQuery(
        'SELECT COUNT(*) AS row_count FROM $quoted',
      )).single['row_count'] as int;
      if (sourceCount != encryptedCount) {
        throw StateError('The encrypted database did not preserve source records.');
      }

      final sourceDigest = await _tableDigest(
        source,
        name,
        columnNames: sourceColumnNames,
      );
      final encryptedDigest = await _tableDigest(
        encrypted,
        name,
        columnNames: sourceColumnNames,
      );
      if (sourceDigest != encryptedDigest) {
        throw StateError('The encrypted database did not preserve source records.');
      }

      final sourceForeignKeys = await _foreignKeySignature(source, name);
      final encryptedForeignKeys = await _foreignKeySignature(encrypted, name);
      if (jsonEncode(sourceForeignKeys) != jsonEncode(encryptedForeignKeys)) {
        throw StateError('The encrypted database did not preserve source relationships.');
      }
    }
  }

  static Future<List<String>> _foreignKeySignature(
    Database db,
    String table,
  ) async {
    final rows = await db.rawQuery(
      'PRAGMA foreign_key_list(${_quoteIdentifier(table)})',
    );
    final signature = rows.map((row) {
      final keys = row.keys.toList()..sort();
      return jsonEncode({for (final key in keys) key: row[key]});
    }).toList()
      ..sort();
    return signature;
  }

  static Future<void> _validateBillReferences(
    Database db,
    Directory billDirectory,
  ) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='entries'",
    );
    if (tables.isEmpty) return;
    final rows = await db.query('entries', columns: ['bill_file']);
    for (final row in rows) {
      final name = row['bill_file'];
      if (name == null || name == '') continue;
      if (name is! String ||
          !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(name) ||
          name.contains('..')) {
        throw StateError('A bill attachment reference is invalid.');
      }
      final attachmentPath = '${billDirectory.path}/$name';
      final attachmentType = await FileSystemEntity.type(
        attachmentPath,
        followLinks: false,
      );
      // Some older installs already contain dangling bill_file references.
      // Preserve those records and references rather than blocking access to
      // the entire ledger. Reject links/directories because they are unsafe.
      if (attachmentType == FileSystemEntityType.link ||
          attachmentType == FileSystemEntityType.directory) {
        throw StateError('A bill attachment reference is not a regular file.');
      }
    }
  }

  static Future<bool> _isPlaintextSqlite(File file) async {
    if (!await file.exists() || await file.length() < 16) return false;
    final handle = await file.open();
    try {
      final header = await handle.read(16);
      return header.length == 16 &&
          String.fromCharCodes(header) == 'SQLite format 3\u0000';
    } finally {
      await handle.close();
    }
  }

  static Future<void> _copyDatabaseSet(String source, String target) async {
    final sourceFile = File(source);
    if (!await sourceFile.exists()) {
      throw StateError('The source database is unavailable.');
    }
    await sourceFile.copy(target);
    for (final suffix in _sidecars) {
      final sidecar = File('$source$suffix');
      if (await sidecar.exists()) {
        await sidecar.copy('$target$suffix');
      }
    }
  }

  static Future<void> _moveSidecars(String source, String target) async {
    for (final suffix in _sidecars) {
      final from = File('$source$suffix');
      if (await from.exists()) {
        final to = File('$target$suffix');
        if (await to.exists()) {
          throw StateError('Conflicting database migration sidecars need recovery.');
        }
        await from.rename(to.path);
      }
    }
  }

  static Future<void> _requireFreeSpace(
    String sourceDatabasePath,
    Directory billDirectory,
    Future<int> Function() availableBytesProvider,
  ) async {
    final databaseBytes = await _databaseSetSize(sourceDatabasePath);
    final photoBytes = await _directorySize(billDirectory);
    // Migration keeps the original in place while creating a staged source,
    // an encrypted database candidate, and an encrypted photo candidate.
    final workingSet = (databaseBytes * 2) + photoBytes;
    final percentageReserve = workingSet ~/ 5;
    const minimumReserve = 64 * 1024 * 1024;
    final requiredBytes = workingSet +
        (percentageReserve > minimumReserve
            ? percentageReserve
            : minimumReserve);
    final availableBytes = await availableBytesProvider();
    if (availableBytes < requiredBytes) {
      throw InsufficientStorageException(
        requiredBytes: requiredBytes,
        availableBytes: availableBytes,
      );
    }
  }

  static Future<int> _databaseSetSize(String path) async {
    var total = 0;
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final file = File('$path$suffix');
      if (await file.exists()) total += await file.length();
    }
    return total;
  }

  static Future<int> _directorySize(Directory directory) async {
    if (!await directory.exists()) return 0;
    var total = 0;
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is Link) {
        throw StateError('Symbolic links are not allowed in bill storage.');
      }
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  static Future<bool> _databaseSetExists(String path) async {
    for (final suffix in ['', ..._sidecars]) {
      if (await File('$path$suffix').exists()) return true;
    }
    return false;
  }

  static Future<void> _deleteDatabaseSet(String path) async {
    // Delete WAL/SHM/journal files before the main file. If interrupted, the
    // main retained copy still exists and cleanup will be retried safely.
    for (final suffix in [..._sidecars, '']) {
      final file = File('$path$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  static Future<void> _writeJournal(String databasePath, String phase) async {
    final journal = File(_journalPath(databasePath));
    final temporary = File('${journal.path}.tmp');
    await temporary.writeAsString(
      '{"format":1,"phase":"$phase"}',
      flush: true,
    );
    if (await journal.exists()) await journal.delete();
    await temporary.rename(journal.path);
  }
}

class _DatabaseSnapshot {
  const _DatabaseSnapshot(
    this.objects,
    this.counts,
    this.digests,
    this.userVersion,
    this.applicationId,
  );

  final List<Map<String, Object?>> objects;
  final Map<String, int> counts;
  final Map<String, String> digests;
  final int userVersion;
  final int applicationId;

  bool matches(_DatabaseSnapshot other) {
    if (userVersion != other.userVersion ||
        applicationId != other.applicationId ||
        counts.length != other.counts.length ||
        digests.length != other.digests.length) {
      return false;
    }
    for (final entry in counts.entries) {
      if (other.counts[entry.key] != entry.value) return false;
      if (other.digests[entry.key] != digests[entry.key]) return false;
    }
    if (objects.length != other.objects.length) return false;
    for (var i = 0; i < objects.length; i++) {
      final left = objects[i];
      final right = other.objects[i];
      for (final key in ['type', 'name', 'tbl_name', 'sql']) {
        if (left[key] != right[key]) return false;
      }
    }
    return true;
  }
}
