// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/link_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

void main() {
  group('findPreviewableUrl', () {
    test('finds the first link', () {
      expect(
        findPreviewableUrl('See https://a.example/x and https://b.example'),
        Uri.parse('https://a.example/x'),
      );
    });

    test('strips punctuation but keeps balanced brackets', () {
      expect(
        findPreviewableUrl('(see https://a.example/x).'),
        Uri.parse('https://a.example/x'),
      );
      expect(
        findPreviewableUrl('https://a.example/Foo_(bar)'),
        Uri.parse('https://a.example/Foo_(bar)'),
      );
    });

    test('ignores matrix links, code, quotes and credentials', () {
      expect(findPreviewableUrl('https://matrix.to/#/@a:b.c'), isNull);
      expect(findPreviewableUrl('`https://a.example`'), isNull);
      expect(findPreviewableUrl('```\nhttps://a.example\n```'), isNull);
      expect(findPreviewableUrl('> <@a:b.c> https://a.example\n\nok'), isNull);
      expect(findPreviewableUrl('https://user:pass@a.example'), isNull);
      expect(findPreviewableUrl('no link'), isNull);
    });
  });

  test('only accepts images from the homeserver', () {
    final preview = LinkPreview.fromResponse(
      Uri.parse('https://a.example'),
      PreviewForUrl.fromJson({
        'og:title': ' Title ',
        'og:image': 'https://tracker.example/i.png',
      }),
    );
    expect(preview?.title, 'Title');
    expect(preview?.image, isNull);
    expect(
      LinkPreview.fromResponse(
        Uri.parse('https://a.example'),
        PreviewForUrl.fromJson({}),
      ),
      isNull,
    );
  });
}
