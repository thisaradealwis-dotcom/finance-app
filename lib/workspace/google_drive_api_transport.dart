import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Supplies a short-lived OAuth access token for the signed-in Google account.
abstract interface class GoogleDriveAccessTokenProvider {
  Future<String> accessToken();
}

class GoogleDriveFilePage {
  const GoogleDriveFilePage({required this.files, this.nextPageToken});
  final List<Map<String, Object?>> files;
  final String? nextPageToken;
}

class GoogleDriveApiException implements Exception {
  const GoogleDriveApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => 'Google Drive API error ($statusCode): $message';
}

/// Direct Google Drive v3 REST transport. OAuth UI, Google Picker, account
/// selection and scope verification remain platform-integration requirements.
class GoogleDriveApiTransport {
  GoogleDriveApiTransport({
    required GoogleDriveAccessTokenProvider tokenProvider,
    http.Client? client,
  })  : _tokenProvider = tokenProvider,
        _client = client ?? http.Client();

  final GoogleDriveAccessTokenProvider _tokenProvider;
  final http.Client _client;
  static const _baseHost = 'www.googleapis.com';

  Future<Map<String, Object?>> createFolder({
    required String name,
    String? parentFolderId,
  }) async {
    _validateName(name);
    if (parentFolderId != null) _validateId(parentFolderId, 'parent folder ID');
    final metadata = <String, Object?>{
      'name': name,
      'mimeType': 'application/vnd.google-apps.folder',
      if (parentFolderId != null) 'parents': [parentFolderId],
    };
    final response = await _send(
      'POST',
      Uri.https(_baseHost, '/drive/v3/files', {'fields': 'id,name,mimeType,parents'}),
      body: utf8.encode(jsonEncode(metadata)),
      headers: {'Content-Type': 'application/json; charset=UTF-8'},
    );
    return _jsonObject(response.bodyBytes);
  }

  Future<Map<String, Object?>> uploadEncryptedFile({
    required String parentFolderId,
    required String name,
    required List<int> encryptedBytes,
    String mimeType = 'application/octet-stream',
  }) async {
    _validateId(parentFolderId, 'parent folder ID');
    _validateName(name);
    if (!RegExp(r'^[A-Za-z0-9.+-]+/[A-Za-z0-9.+-]+$').hasMatch(mimeType)) {
      throw ArgumentError('Drive MIME type is invalid.');
    }
    if (encryptedBytes.isEmpty || encryptedBytes.length > 64 * 1024 * 1024) {
      throw ArgumentError('Encrypted file must be between 1 byte and 64 MiB.');
    }
    final boundary = 'financeapp_${DateTime.now().microsecondsSinceEpoch}';
    final metadata = utf8.encode(jsonEncode({
      'name': name,
      'parents': [parentFolderId],
      'mimeType': mimeType,
    }));
    final prefix = utf8.encode(
      '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n',
    );
    final middle = utf8.encode(
      '\r\n--$boundary\r\n'
      'Content-Type: $mimeType\r\n\r\n',
    );
    final suffix = utf8.encode('\r\n--$boundary--');
    final bytes = BytesBuilder(copy: false)
      ..add(prefix)
      ..add(metadata)
      ..add(middle)
      ..add(encryptedBytes)
      ..add(suffix);
    final response = await _send(
      'POST',
      Uri.https(_baseHost, '/upload/drive/v3/files', {
        'uploadType': 'multipart',
        'fields': 'id,name,mimeType,parents,size,modifiedTime',
      }),
      body: bytes.takeBytes(),
      headers: {'Content-Type': 'multipart/related; boundary=$boundary'},
    );
    return _jsonObject(response.bodyBytes);
  }

  Future<GoogleDriveFilePage> listChildren({
    required String folderId,
    String? pageToken,
    int pageSize = 100,
  }) async {
    _validateId(folderId, 'folder ID');
    if (pageSize < 1 || pageSize > 1000) {
      throw ArgumentError.value(pageSize, 'pageSize');
    }
    final escapedId = folderId.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    final response = await _send(
      'GET',
      Uri.https(_baseHost, '/drive/v3/files', {
        'q': "'$escapedId' in parents and trashed = false",
        'pageSize': '$pageSize',
        'orderBy': 'name',
        'fields': 'nextPageToken,files(id,name,mimeType,size,modifiedTime,parents)',
        if (pageToken != null) 'pageToken': pageToken,
      }),
    );
    final root = _jsonObject(response.bodyBytes);
    final files = root['files'];
    if (files is! List) throw const FormatException('Drive files response is malformed.');
    final mapped = files.map((item) {
      if (item is! Map) throw const FormatException('Drive file metadata is malformed.');
      return Map<String, Object?>.from(item);
    }).toList(growable: false);
    final nextPageToken = root['nextPageToken'];
    if (nextPageToken != null && nextPageToken is! String) {
      throw const FormatException('Drive page token is malformed.');
    }
    return GoogleDriveFilePage(files: mapped, nextPageToken: nextPageToken as String?);
  }

  Future<Uint8List> downloadFile(String fileId) async {
    _validateId(fileId, 'file ID');
    final response = await _send(
      'GET',
      Uri.https(_baseHost, '/drive/v3/files/$fileId', {'alt': 'media'}),
      expectJson: false,
    );
    if (response.bodyBytes.length > 64 * 1024 * 1024) {
      throw const FormatException('Drive download exceeds the 64 MiB safety limit.');
    }
    return response.bodyBytes;
  }

  Future<Map<String, Object?>> shareFolder({
    required String folderId,
    required String memberEmail,
  }) async {
    _validateId(folderId, 'folder ID');
    final email = memberEmail.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email) ||
        email.length > 254) {
      throw ArgumentError('A valid Google account email is required.');
    }
    final response = await _send(
      'POST',
      Uri.https(_baseHost, '/drive/v3/files/$folderId/permissions', {
        'sendNotificationEmail': 'false',
        'fields': 'id,type,role,emailAddress',
      }),
      body: utf8.encode(jsonEncode({
        'type': 'user',
        'role': 'writer',
        'emailAddress': email,
      })),
      headers: {'Content-Type': 'application/json; charset=UTF-8'},
    );
    return _jsonObject(response.bodyBytes);
  }

  Future<void> revokeFolderAccess({
    required String folderId,
    required String permissionId,
  }) async {
    _validateId(folderId, 'folder ID');
    _validateId(permissionId, 'permission ID');
    await _send(
      'DELETE',
      Uri.https(_baseHost, '/drive/v3/files/$folderId/permissions/$permissionId'),
      expectJson: false,
      acceptedStatuses: {200, 204},
    );
  }

  Future<void> deleteFile(String fileId) async {
    _validateId(fileId, 'file ID');
    await _send(
      'DELETE',
      Uri.https(_baseHost, '/drive/v3/files/$fileId'),
      expectJson: false,
      acceptedStatuses: {200, 204},
    );
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    List<int>? body,
    Map<String, String> headers = const {},
    bool expectJson = true,
    Set<int> acceptedStatuses = const {200, 201},
  }) async {
    final token = (await _tokenProvider.accessToken()).trim();
    if (token.isEmpty || token.contains(RegExp(r'\s'))) {
      throw StateError('Google OAuth access token provider returned an invalid token.');
    }
    final request = http.Request(method, uri)
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Accept': expectJson ? 'application/json' : '*/*',
        ...headers,
      });
    if (body != null) request.bodyBytes = body;
    final streamed = await _client.send(request);
    final response = await http.Response.fromStream(streamed);
    if (!acceptedStatuses.contains(response.statusCode)) {
      var message = 'Request failed.';
      try {
        final value = _jsonObject(response.bodyBytes);
        final error = value['error'];
        if (error is Map && error['message'] is String) {
          message = error['message'] as String;
        }
      } catch (_) {
        // Do not log response bodies, OAuth tokens or encrypted payloads.
      }
      throw GoogleDriveApiException(response.statusCode, message);
    }
    return response;
  }

  static Map<String, Object?> _jsonObject(List<int> bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) throw const FormatException('Google Drive response is malformed.');
    return Map<String, Object?>.from(decoded);
  }

  static void _validateName(String name) {
    if (name.trim().isEmpty || name.length > 255 ||
        name.contains('/') || name.contains(r'\')) {
      throw ArgumentError('Drive file or folder name is invalid.');
    }
  }

  static void _validateId(String id, String label) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,512}$').hasMatch(id)) {
      throw ArgumentError('Drive $label is invalid.');
    }
  }

  void close() => _client.close();
}
).hasMatch(mimeType)) {
      throw ArgumentError('Drive MIME type is invalid.');
    }
    if (encryptedBytes.isEmpty || encryptedBytes.length > 64 * 1024 * 1024) {
      throw ArgumentError('Encrypted file must be between 1 byte and 64 MiB.');
    }
    final boundary = 'financeapp_${DateTime.now().microsecondsSinceEpoch}';
    final metadata = utf8.encode(jsonEncode({
      'name': name,
      'parents': [parentFolderId],
      'mimeType': mimeType,
    }));
    final prefix = utf8.encode(
      '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n',
    );
    final middle = utf8.encode(
      '\r\n--$boundary\r\n'
      'Content-Type: $mimeType\r\n\r\n',
    );
    final suffix = utf8.encode('\r\n--$boundary--');
    final bytes = BytesBuilder(copy: false)
      ..add(prefix)
      ..add(metadata)
      ..add(middle)
      ..add(encryptedBytes)
      ..add(suffix);
    final response = await _send(
      'POST',
      Uri.https(_baseHost, '/upload/drive/v3/files', {
        'uploadType': 'multipart',
        'fields': 'id,name,mimeType,parents,size,modifiedTime',
      }),
      body: bytes.takeBytes(),
      headers: {'Content-Type': 'multipart/related; boundary=$boundary'},
    );
    return _jsonObject(response.bodyBytes);
  }

  Future<GoogleDriveFilePage> listChildren({
    required String folderId,
    String? pageToken,
    int pageSize = 100,
  }) async {
    _validateId(folderId, 'folder ID');
    if (pageSize < 1 || pageSize > 1000) {
      throw ArgumentError.value(pageSize, 'pageSize');
    }
    final escapedId = folderId.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    final response = await _send(
      'GET',
      Uri.https(_baseHost, '/drive/v3/files', {
        'q': "'$escapedId' in parents and trashed = false",
        'pageSize': '$pageSize',
        'orderBy': 'name',
        'fields': 'nextPageToken,files(id,name,mimeType,size,modifiedTime,parents)',
        if (pageToken != null) 'pageToken': pageToken,
      }),
    );
    final root = _jsonObject(response.bodyBytes);
    final files = root['files'];
    if (files is! List) throw const FormatException('Drive files response is malformed.');
    final mapped = files.map((item) {
      if (item is! Map) throw const FormatException('Drive file metadata is malformed.');
      return Map<String, Object?>.from(item);
    }).toList(growable: false);
    final nextPageToken = root['nextPageToken'];
    if (nextPageToken != null && nextPageToken is! String) {
      throw const FormatException('Drive page token is malformed.');
    }
    return GoogleDriveFilePage(files: mapped, nextPageToken: nextPageToken as String?);
  }

  Future<Uint8List> downloadFile(String fileId) async {
    _validateId(fileId, 'file ID');
    final response = await _send(
      'GET',
      Uri.https(_baseHost, '/drive/v3/files/$fileId', {'alt': 'media'}),
      expectJson: false,
    );
    if (response.bodyBytes.length > 64 * 1024 * 1024) {
      throw const FormatException('Drive download exceeds the 64 MiB safety limit.');
    }
    return response.bodyBytes;
  }

  Future<Map<String, Object?>> shareFolder({
    required String folderId,
    required String memberEmail,
  }) async {
    _validateId(folderId, 'folder ID');
    final email = memberEmail.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email) ||
        email.length > 254) {
      throw ArgumentError('A valid Google account email is required.');
    }
    final response = await _send(
      'POST',
      Uri.https(_baseHost, '/drive/v3/files/$folderId/permissions', {
        'sendNotificationEmail': 'false',
        'fields': 'id,type,role,emailAddress',
      }),
      body: utf8.encode(jsonEncode({
        'type': 'user',
        'role': 'writer',
        'emailAddress': email,
      })),
      headers: {'Content-Type': 'application/json; charset=UTF-8'},
    );
    return _jsonObject(response.bodyBytes);
  }

  Future<void> revokeFolderAccess({
    required String folderId,
    required String permissionId,
  }) async {
    _validateId(folderId, 'folder ID');
    _validateId(permissionId, 'permission ID');
    await _send(
      'DELETE',
      Uri.https(_baseHost, '/drive/v3/files/$folderId/permissions/$permissionId'),
      expectJson: false,
      acceptedStatuses: {200, 204},
    );
  }

  Future<void> deleteFile(String fileId) async {
    _validateId(fileId, 'file ID');
    await _send(
      'DELETE',
      Uri.https(_baseHost, '/drive/v3/files/$fileId'),
      expectJson: false,
      acceptedStatuses: {200, 204},
    );
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    List<int>? body,
    Map<String, String> headers = const {},
    bool expectJson = true,
    Set<int> acceptedStatuses = const {200, 201},
  }) async {
    final token = (await _tokenProvider.accessToken()).trim();
    if (token.isEmpty || token.contains(RegExp(r'\s'))) {
      throw StateError('Google OAuth access token provider returned an invalid token.');
    }
    final request = http.Request(method, uri)
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Accept': expectJson ? 'application/json' : '*/*',
        ...headers,
      });
    if (body != null) request.bodyBytes = body;
    final streamed = await _client.send(request);
    final response = await http.Response.fromStream(streamed);
    if (!acceptedStatuses.contains(response.statusCode)) {
      var message = 'Request failed.';
      try {
        final value = _jsonObject(response.bodyBytes);
        final error = value['error'];
        if (error is Map && error['message'] is String) {
          message = error['message'] as String;
        }
      } catch (_) {
        // Do not log response bodies, OAuth tokens or encrypted payloads.
      }
      throw GoogleDriveApiException(response.statusCode, message);
    }
    return response;
  }

  static Map<String, Object?> _jsonObject(List<int> bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) throw const FormatException('Google Drive response is malformed.');
    return Map<String, Object?>.from(decoded);
  }

  static void _validateName(String name) {
    if (name.trim().isEmpty || name.length > 255 ||
        name.contains('/') || name.contains(r'\')) {
      throw ArgumentError('Drive file or folder name is invalid.');
    }
  }

  static void _validateId(String id, String label) {
    if (id.trim().isEmpty || id.length > 512 || id.contains('/') ||
        id.contains(r'\') || id.contains(RegExp(r'\s'))) {
      throw ArgumentError('Drive $label is invalid.');
    }
  }

  void close() => _client.close();
}
