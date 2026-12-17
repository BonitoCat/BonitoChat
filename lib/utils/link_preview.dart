// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:matrix/matrix.dart';

class LinkPreview {
  final Uri url;
  final String? title;
  final String? description;
  final String? siteName;
  final Uri? image;

  const LinkPreview({
    required this.url,
    this.title,
    this.description,
    this.siteName,
    this.image,
  });

  static LinkPreview? fromResponse(Uri url, PreviewForUrl response) {
    String? read(String key) {
      final value = response.additionalProperties[key];
      if (value is! String) return null;

      final text = value.trim();
      return text.isEmpty ? null : text;
    }

    final title = read('og:title');
    final description = read('og:description');
    if (title == null && description == null) return null;

    final image = response.ogImage;
    return LinkPreview(
      url: url,
      title: title,
      description: description,
      siteName: read('og:site_name'),
      image: image?.scheme == 'mxc' ? image : null,
    );
  }
}

final RegExp _urlPattern = RegExp(
  r'''https?://[^\s<>"'`]+''',
  caseSensitive: false,
);
final RegExp _codePattern = RegExp(r'```[\s\S]*?```|`[^`\n]*`');
final RegExp _replyFallbackPattern = RegExp(r'^(> .*\n)+\n?');
final RegExp _trailingPunctuation = RegExp(r'[.,;:!?*_~]+$');

Uri? findPreviewableUrl(String body) {
  final text = body
      .replaceFirst(_replyFallbackPattern, '')
      .replaceAll(_codePattern, ' ');
  for (final match in _urlPattern.allMatches(text)) {
    final url = Uri.tryParse(_stripTrailing(match[0]!));
    if (url == null || url.host.isEmpty) continue;
    if (url.host.toLowerCase() == 'matrix.to') continue;
    if (url.userInfo.isNotEmpty) continue;

    return url;
  }
  return null;
}

String _stripTrailing(String url) {
  var result = url;
  while (true) {
    var next = result.replaceFirst(_trailingPunctuation, '');
    for (final (open, close) in [('(', ')'), ('[', ']')]) {
      if (next.endsWith(close) &&
          open.allMatches(next).length < close.allMatches(next).length) {
        next = next.substring(0, next.length - 1);
      }
    }
    if (next == result) return result;
    result = next;
  }
}

abstract class LinkPreviewLoader {
  static const int _maxEntries = 200;
  static final Map<String, Future<LinkPreview?>> _cache = {};

  static bool isEnabledFor(Room room) {
    if (!AppSettings.linkPreviews.value) return false;

    // The homeserver sees every link it previews, which would leak parts of
    // end-to-end encrypted messages:
    return !room.encrypted || AppSettings.linkPreviewsInEncryptedChats.value;
  }

  static Future<LinkPreview?> load(Client client, Uri url) {
    final key = '${client.clientName}|$url';
    final cached = _cache.remove(key);
    final future = cached ?? _request(client, url);
    _cache[key] = future;
    if (_cache.length > _maxEntries) _cache.remove(_cache.keys.first);

    return future;
  }

  static Future<LinkPreview?> _request(Client client, Uri url) async {
    try {
      return LinkPreview.fromResponse(url, await client.getUrlPreview(url));
    } catch (e) {
      Logs().d('No link preview available', e);
      return null;
    }
  }
}
