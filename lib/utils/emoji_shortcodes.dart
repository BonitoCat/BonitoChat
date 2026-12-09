import 'package:markdown/markdown.dart' show emojis;

abstract class EmojiShortcodes {
  static Map<String, List<String>>? _byEmoji;

  static String normalize(String emoji) => emoji.replaceAll('️', '');

  static Map<String, List<String>> get _reverse {
    final Map<String, List<String>>? cached = _byEmoji;
    if (cached != null) return cached;

    final Map<String, List<String>> map = <String, List<String>>{};
    for (final MapEntry<String, String> entry in emojis.entries) {
      map.putIfAbsent(normalize(entry.value), () => <String>[]).add(entry.key);
    }
    for (final List<String> names in map.values) {
      names.sort(_preferReadable);
    }

    return _byEmoji = map;
  }

  static int _preferReadable(String a, String b) {
    final bool aLetter = RegExp(r'^[a-z]').hasMatch(a);
    final bool bLetter = RegExp(r'^[a-z]').hasMatch(b);
    if (aLetter != bLetter) return aLetter ? -1 : 1;

    return a.length.compareTo(b.length);
  }

  static List<String> shortcodesFor(String emoji) =>
      _reverse[normalize(emoji)] ?? const <String>[];

  static String? shortcodeFor(String emoji) {
    final List<String> names = shortcodesFor(emoji);
    if (names.isEmpty) return null;

    return names.first;
  }

  static List<MapEntry<String, String>> search(String query) {
    final String needle = query.toLowerCase();
    final List<MapEntry<String, String>> matches = emojis.entries
        .where((MapEntry<String, String> entry) => entry.key.contains(needle))
        .toList();

    matches.sort((MapEntry<String, String> a, MapEntry<String, String> b) {
      final int indexA = a.key.indexOf(needle);
      final int indexB = b.key.indexOf(needle);
      if (indexA != indexB) return indexA.compareTo(indexB);

      return a.key.length.compareTo(b.key.length);
    });

    return matches;
  }
}
