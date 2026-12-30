import 'dart:convert';

import 'package:finance_app/workspaces/workspace_invite_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 30, 12);

  test('creates a 256-bit token and stores only a digest for server persistence', () async {
    final invite = await WorkspaceInvitePayload.create(now: now);
    final bytes = base64Url.decode(base64Url.normalize(invite.token));
    expect(bytes, hasLength(32));
    expect(invite.tokenDigest, isNot(invite.token));
    expect(invite.tokenDigest, hasLength(43));
    expect(invite.createdAt, now);
    expect(invite.expiresAt, now.add(const Duration(hours: 24)));
  });

  test('each invitation gets a different high-entropy token', () async {
    final first = await WorkspaceInvitePayload.create(now: now);
    final second = await WorkspaceInvitePayload.create(now: now);
    expect(second.token, isNot(first.token));
    expect(second.tokenDigest, isNot(first.tokenDigest));
  });

  test('round trips only the Finance App invite URI', () async {
    final invite = await WorkspaceInvitePayload.create(now: now);
    expect(WorkspaceInvitePayload.tokenFromUri(invite.uri), invite.token);
    expect(WorkspaceInvitePayload.tokenFromUri(Uri.parse('https://example.com/?token=${invite.token}')), isNull);
    expect(WorkspaceInvitePayload.tokenFromUri(Uri.parse('financeapp://other?token=${invite.token}')), isNull);
  });

  test('rejects malformed, duplicated and short tokens', () {
    final tokenA = List.filled(43, 'a').join();
    final tokenB = List.filled(43, 'b').join();
    final invalidToken = List.filled(43, '!').join();
    final duplicate = Uri(
      scheme: 'financeapp',
      host: 'invite',
      queryParametersAll: {'token': [tokenA, tokenB]},
    );
    expect(WorkspaceInvitePayload.tokenFromUri(Uri.parse('financeapp://invite?token=short')), isNull);
    expect(WorkspaceInvitePayload.tokenFromUri(duplicate), isNull);
    expect(
      WorkspaceInvitePayload.tokenFromUri(
        Uri(scheme: 'financeapp', host: 'invite', queryParameters: {'token': invalidToken}),
      ),
      isNull,
    );
  });

  test('invitation lifetime is bounded', () async {
    await expectLater(
      WorkspaceInvitePayload.create(now: now, validity: Duration.zero),
      throwsArgumentError,
    );
    await expectLater(
      WorkspaceInvitePayload.create(now: now, validity: const Duration(days: 8)),
      throwsArgumentError,
    );
  });
}
