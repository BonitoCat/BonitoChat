// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Globs as used by Matrix server ACLs and policy lists: `*` matches any
/// number of characters and `?` exactly one.
class GlobPattern {
  final String pattern;
  final RegExp _regExp;

  GlobPattern(this.pattern)
    : _regExp = RegExp(
        '^${RegExp.escape(pattern).replaceAll(RegExp(r'(\\\*)+'), '.*').replaceAll(r'\?', '.')}\$',
        caseSensitive: false,
        dotAll: true,
      );

  static bool isLiteral(String pattern) =>
      !pattern.contains('*') && !pattern.contains('?');

  bool matches(String input) => _regExp.hasMatch(input);
}

/// The domain of a Matrix ID without the port.
String? serverNameOf(String userId) {
  final separator = userId.indexOf(':');
  if (separator < 0) return null;

  return userId.substring(separator + 1).replaceFirst(RegExp(r':\d+$'), '');
}
