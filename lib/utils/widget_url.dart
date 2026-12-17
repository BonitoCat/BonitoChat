// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

extension WidgetUrlExtension on MatrixWidget {
  /// The SDK's own method throws for widgets with data and loads the profile
  /// even if the URL doesn't need it:
  /// https://github.com/famedly/matrix-dart-sdk/blob/main/lib/msc_extensions/msc_1236_widgets/src/widget.dart
  Future<Uri?> resolveUrl() async {
    final userId = room.client.userID!;
    final needsProfile =
        url.contains(r'$matrix_display_name') ||
        url.contains(r'$matrix_avatar_url');
    final profile = needsProfile
        ? await room.client.getProfileFromUserId(userId)
        : null;

    return fillWidgetUrl(url, {
      for (final entry in (data ?? const <String, dynamic>{}).entries)
        if (entry.value is String || entry.value is num || entry.value is bool)
          entry.key: entry.value.toString(),
      'matrix_user_id': userId,
      'matrix_room_id': room.id,
      'matrix_display_name': profile?.displayName ?? userId.localpart ?? '',
      'matrix_avatar_url': profile?.avatarUrl?.toString() ?? '',
      'matrix_widget_id': id ?? '',
    });
  }
}

/// Returns null if the result is nothing a browser should open.
Uri? fillWidgetUrl(String template, Map<String, String> variables) {
  final filled = template.replaceAllMapped(RegExp(r'\$([A-Za-z0-9_]+)'), (
    match,
  ) {
    final value = variables[match[1]];
    return value == null ? match[0]! : Uri.encodeComponent(value);
  });
  final uri = Uri.tryParse(filled);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;

  return uri;
}
