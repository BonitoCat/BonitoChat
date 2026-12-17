// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/glob_pattern.dart';
import 'package:fluffychat/utils/invite_permissions.dart';
import 'package:fluffychat/utils/widget_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InvitePermissions', () {
    test('reads the simple switch', () {
      expect(
        InvitePermissions.fromContent(
          blocking: {'default_action': 'block'},
          filtering: {},
        ).blockAll,
        isTrue,
      );
    });

    test('survives a round trip and keeps unknown fields', () {
      const permissions = InvitePermissions(
        blockAll: true,
        allowed: {'@friend:a.example', 'b.example'},
        blocked: {'@spam:a.example', 'spam.example'},
      );
      final content = permissions.toFilteringContent({
        'ignored_users': ['@x:y.example'],
      });
      expect(content['ignored_users'], ['@x:y.example']);
      expect(content['allowed_users'], ['@friend:a.example']);
      expect(content['allowed_servers'], ['b.example']);
      expect(content['blocked_servers'], ['spam.example', '*']);

      final parsed = InvitePermissions.fromContent(
        blocking: {},
        filtering: content,
      );
      expect(parsed.blockAll, isTrue);
      expect(parsed.allowed, permissions.allowed);
      expect(parsed.blocked, permissions.blocked);
    });

    test('validates entries', () {
      expect(InvitePermissions.isValidEntry('@a:b.example'), isTrue);
      expect(InvitePermissions.isValidEntry('*.example'), isTrue);
      expect(InvitePermissions.isValidEntry('@nodomain'), isFalse);
      expect(InvitePermissions.isValidEntry('*'), isFalse);
      expect(InvitePermissions.isValidEntry(''), isFalse);
    });
  });

  test('GlobPattern matches the whole input only', () {
    expect(
      GlobPattern('@spam*:evil.example').matches('@spam1:evil.example'),
      isTrue,
    );
    expect(GlobPattern('*.evil.example').matches('evil.example'), isFalse);
    expect(GlobPattern('evil?example').matches('evil.example'), isTrue);
    expect(GlobPattern('evil.example').matches('evilxexample'), isFalse);
    expect(GlobPattern('evil.example').matches('not.evil.example'), isFalse);
    expect(serverNameOf('@a:b.example:8448'), 'b.example');
  });

  group('fillWidgetUrl', () {
    test('encodes variables', () {
      expect(
        fillWidgetUrl(
          r'https://w.example/?u=$matrix_user_id&r=$matrix_room_id&x=$other',
          {'matrix_user_id': '@a:b&c', 'matrix_room_id': '!r'},
        ).toString(),
        r'https://w.example/?u=%40a%3Ab%26c&r=!r&x=$other',
      );
    });

    test('only allows web addresses', () {
      expect(fillWidgetUrl('javascript:alert(1)', {}), isNull);
      expect(fillWidgetUrl('file:///etc/passwd', {}), isNull);
    });
  });
}
