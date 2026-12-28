import 'dart:convert';

import 'package:finance_app/workspace/google_drive_api_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FixedTokenProvider implements GoogleDriveAccessTokenProvider {
  FixedTokenProvider(this.value);
  final String value;
  @override
  Future<String> accessToken() async => value;
}

void main() {
  test('Drive transport creates folder, uploads ciphertext, lists, downloads and shares', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/drive/v3/files' && request.method == 'POST') {
        return http.Response(
          jsonEncode({'id': 'folder-1', 'name': 'Family finance', 'mimeType': 'application/vnd.google-apps.folder'}),
          200,
        );
      }
      if (request.url.path == '/upload/drive/v3/files') {
        expect(request.headers['content-type'], contains('multipart/related'));
        expect(request.body, isNot(contains('merchant name or amount')));
        expect(_containsSequence(request.bodyBytes, [1, 2, 3, 4]), isTrue);
        return http.Response(jsonEncode({'id': 'file-1', 'name': 'device_1_change.enc'}), 200);
      }
      if (request.url.path == '/drive/v3/files' && request.method == 'GET') {
        expect(request.url.queryParameters['q'], contains("'folder-1' in parents"));
        return http.Response(jsonEncode({
          'files': [{'id': 'file-1', 'name': 'device_1_change.enc'}],
          'nextPageToken': 'next-page-token',
        }), 200);
      }
      if (request.url.path == '/drive/v3/files/file-1' && request.url.queryParameters['alt'] == 'media') {
        return http.Response.bytes([9, 8, 7], 200);
      }
      if (request.url.path == '/drive/v3/files/folder-1/permissions') {
        final body = jsonDecode(request.body) as Map;
        expect(body['type'], 'user');
        expect(body['role'], 'writer');
        expect(body['emailAddress'], 'member@example.com');
        return http.Response(jsonEncode({'id': 'permission-1', 'role': 'writer'}), 200);
      }
      if (request.url.path == '/drive/v3/files/folder-1/permissions/permission-1' ||
          request.url.path == '/drive/v3/files/file-1') {
        return http.Response('', 204);
      }
      return http.Response('unexpected route', 404);
    });
    final transport = GoogleDriveApiTransport(
      tokenProvider: FixedTokenProvider('short-lived-test-token'),
      client: client,
    );

    final folder = await transport.createFolder(name: 'Family finance');
    expect(folder['id'], 'folder-1');

    final uploaded = await transport.uploadEncryptedFile(
      parentFolderId: 'folder-1',
      name: 'device_1_change.enc',
      encryptedBytes: [1, 2, 3, 4],
    );
    expect(uploaded['id'], 'file-1');

    final children = await transport.listChildren(folderId: 'folder-1');
    expect(children.files, hasLength(1));
    expect(children.files.single['id'], 'file-1');
    expect(children.nextPageToken, 'next-page-token');

    expect(await transport.downloadFile('file-1'), [9, 8, 7]);

    final permission = await transport.shareFolder(
      folderId: 'folder-1',
      memberEmail: 'member@example.com',
    );
    expect(permission['id'], 'permission-1');

    await transport.revokeFolderAccess(folderId: 'folder-1', permissionId: 'permission-1');
    await transport.deleteFile('file-1');

    expect(requests, hasLength(7));
    for (final request in requests) {
      expect(request.headers['authorization'], 'Bearer short-lived-test-token');
    }
    transport.close();
  });

  test('invalid identifiers and invitation email are rejected before network access', () async {
    var calls = 0;
    final transport = GoogleDriveApiTransport(
      tokenProvider: FixedTokenProvider('token'),
      client: MockClient((request) async {
        calls++;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      transport.uploadEncryptedFile(
        parentFolderId: 'folder/escape', name: 'x.enc', encryptedBytes: [1],
      ),
      throwsArgumentError,
    );
    await expectLater(
      transport.shareFolder(folderId: 'folder-1', memberEmail: 'not-an-email'),
      throwsArgumentError,
    );
    await expectLater(
      transport.createFolder(name: '../escape'),
      throwsArgumentError,
    );
    expect(calls, 0);
    transport.close();
  });

  test('OAuth errors are surfaced without exposing token in exception', () async {
    final transport = GoogleDriveApiTransport(
      tokenProvider: FixedTokenProvider('private-token-value'),
      client: MockClient((request) async => http.Response(
        jsonEncode({'error': {'message': 'Insufficient permissions'}}),
        403,
      )),
    );
    try {
      await transport.createFolder(name: 'Family');
      fail('Expected Drive permission error.');
    } on GoogleDriveApiException catch (error) {
      expect(error.statusCode, 403);
      expect(error.message, 'Insufficient permissions');
      expect(error.toString(), isNot(contains('private-token-value')));
    } finally {
      transport.close();
    }
  });

  test('empty OAuth token is rejected', () async {
    final transport = GoogleDriveApiTransport(
      tokenProvider: FixedTokenProvider(' '),
      client: MockClient((request) async => http.Response('{}', 200)),
    );
    await expectLater(transport.createFolder(name: 'Family'), throwsStateError);
    transport.close();
  });
}

bool _containsSequence(List<int> bytes, List<int> sequence) {
  for (var start = 0; start <= bytes.length - sequence.length; start++) {
    var matches = true;
    for (var offset = 0; offset < sequence.length; offset++) {
      if (bytes[start + offset] != sequence[offset]) {
        matches = false;
        break;
      }
    }
    if (matches) return true;
  }
  return false;
}
