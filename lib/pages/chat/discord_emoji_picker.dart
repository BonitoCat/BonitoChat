import 'dart:math';

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/emoji_shortcodes.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DiscordEmojiPicker extends StatefulWidget {
  final void Function(Emoji emoji, bool keepOpen) onSelected;
  final VoidCallback onClose;

  const DiscordEmojiPicker({
    required this.onSelected,
    required this.onClose,
    super.key,
  });

  static List<String> get recentEmojis => _DiscordEmojiPickerState._recentCache;

  static Future<void> preloadRecents() async {
    if (_DiscordEmojiPickerState._recentCache.isNotEmpty) return;

    final SharedPreferences preferences = await SharedPreferences.getInstance();
    _DiscordEmojiPickerState._recentCache =
        preferences.getStringList(_DiscordEmojiPickerState._recentKey) ??
        <String>[];
  }

  static Future<void> rememberRecent(String emoji) async {
    final List<String> updated = <String>[
      emoji,
      ..._DiscordEmojiPickerState._recentCache.where(
        (String char) => char != emoji,
      ),
    ].take(_DiscordEmojiPickerState._maxRecents).toList();
    _DiscordEmojiPickerState._recentCache = updated;

    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      _DiscordEmojiPickerState._recentKey,
      updated,
    );
  }

  @override
  State<DiscordEmojiPicker> createState() => _DiscordEmojiPickerState();
}

class _EmojiSection {
  final Category category;
  final List<Emoji> emojis;

  const _EmojiSection(this.category, this.emojis);
}

class _DiscordEmojiPickerState extends State<DiscordEmojiPicker> {
  static const String _recentKey = 'bonitochat.recent_emojis';
  static const int _maxRecents = 27;
  static const double _cellSize = 44;
  static const double _headerHeight = 32;
  static const double _gridPadding = 8;

  static List<String> _recentCache = <String>[];

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<Emoji?> _hovered = ValueNotifier<Emoji?>(null);

  List<CategoryEmoji> _emojiSet = defaultEmojiSet;
  Map<String, Emoji> _byChar = <String, Emoji>{};
  List<String> _recents = _recentCache;
  Category _activeCategory = Category.SMILEYS;
  int _columns = 8;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateActiveCategory);
    _loadRecents();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Locale locale = Localizations.localeOf(context);
    _emojiSet = locale.languageCode == 'de' ? emojiSetGerman : defaultEmojiSet;
    _byChar = <String, Emoji>{
      for (final CategoryEmoji category in _emojiSet)
        for (final Emoji emoji in category.emoji) emoji.emoji: emoji,
    };
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    _hovered.dispose();
    super.dispose();
  }

  Future<void> _loadRecents() async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final List<String> stored =
        preferences.getStringList(_recentKey) ?? <String>[];
    if (!mounted) return;

    setState(() {
      _recents = _recentCache = stored;
    });
  }

  Future<void> _rememberRecent(Emoji emoji) async {
    final List<String> updated = <String>[
      emoji.emoji,
      ..._recents.where((String char) => char != emoji.emoji),
    ].take(_maxRecents).toList();
    _recentCache = updated;
    if (mounted) {
      setState(() {
        _recents = updated;
      });
    }

    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(_recentKey, updated);
  }

  List<_EmojiSection> get _sections {
    final List<Emoji> recentEmojis = _recents
        .map((String char) => _byChar[char])
        .whereType<Emoji>()
        .toList();

    return <_EmojiSection>[
      if (recentEmojis.isNotEmpty) _EmojiSection(Category.RECENT, recentEmojis),
      for (final CategoryEmoji category in _emojiSet)
        _EmojiSection(category.category, category.emoji),
    ];
  }

  List<Emoji> get _searchResults {
    final String query = _query.toLowerCase();

    return <Emoji>[
      for (final CategoryEmoji category in _emojiSet)
        for (final Emoji emoji in category.emoji)
          if (emoji.name.toLowerCase().contains(query) ||
              EmojiShortcodes.shortcodesFor(
                emoji.emoji,
              ).any((String code) => code.contains(query)))
            emoji,
    ];
  }

  double _sectionHeight(_EmojiSection section) =>
      _headerHeight + (section.emojis.length / _columns).ceil() * _cellSize;

  void _updateActiveCategory() {
    if (_query.isNotEmpty) return;

    final double offset = _scrollController.offset + 1;
    double start = 0;
    Category active = Category.SMILEYS;
    for (final _EmojiSection section in _sections) {
      if (start > offset) break;

      active = section.category;
      start += _sectionHeight(section);
    }
    if (active == _activeCategory) return;

    setState(() {
      _activeCategory = active;
    });
  }

  void _jumpTo(Category category) {
    if (_query.isNotEmpty) {
      _searchController.clear();
      setState(() {
        _query = '';
      });
    }

    double offset = 0;
    for (final _EmojiSection section in _sections) {
      if (section.category == category) break;

      offset += _sectionHeight(section);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;

      _scrollController.jumpTo(
        min(offset, _scrollController.position.maxScrollExtent),
      );
    });
    setState(() {
      _activeCategory = category;
    });
  }

  void _select(Emoji emoji) {
    final bool keepOpen = HardwareKeyboard.instance.isShiftPressed;
    _rememberRecent(emoji);
    widget.onSelected(emoji, keepOpen);
  }

  String _categoryLabel(L10n l10n, Category category) => switch (category) {
    Category.RECENT => l10n.emojiCategoryRecent,
    Category.SMILEYS => l10n.emojiCategorySmileys,
    Category.ANIMALS => l10n.emojiCategoryAnimals,
    Category.FOODS => l10n.emojiCategoryFood,
    Category.ACTIVITIES => l10n.emojiCategoryActivities,
    Category.TRAVEL => l10n.emojiCategoryTravel,
    Category.OBJECTS => l10n.emojiCategoryObjects,
    Category.SYMBOLS => l10n.emojiCategorySymbols,
    Category.FLAGS => l10n.emojiCategoryFlags,
  };

  IconData _categoryIcon(Category category) => switch (category) {
    Category.RECENT => Icons.access_time,
    Category.SMILEYS => Icons.emoji_emotions_outlined,
    Category.ANIMALS => Icons.pets_outlined,
    Category.FOODS => Icons.fastfood_outlined,
    Category.ACTIVITIES => Icons.sports_soccer_outlined,
    Category.TRAVEL => Icons.directions_car_outlined,
    Category.OBJECTS => Icons.lightbulb_outline,
    Category.SYMBOLS => Icons.emoji_symbols_outlined,
    Category.FLAGS => Icons.flag_outlined,
  };

  Widget _buildHeader(ThemeData theme, String label) {
    return SizedBox(
      height: _headerHeight,
      child: Padding(
        padding: const EdgeInsets.only(left: 4, top: 10),
        child: Text(
          label.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(List<Emoji> emojis) {
    return SliverGrid(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _columns,
        mainAxisExtent: _cellSize,
      ),
      delegate: SliverChildBuilderDelegate(
        (BuildContext context, int i) => _EmojiCell(
          emoji: emojis[i],
          onTap: () => _select(emojis[i]),
          onHover: (bool hovering) {
            if (hovering) {
              _hovered.value = emojis[i];
              return;
            }
            if (_hovered.value == emojis[i]) {
              _hovered.value = null;
            }
          },
        ),
        childCount: emojis.length,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final L10n l10n = L10n.of(context);
    final List<_EmojiSection> sections = _sections;

    final Widget search = Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: TextField(
        controller: _searchController,
        autofocus: true,
        onChanged: (String value) {
          setState(() {
            _query = value.trim();
          });
          if (_scrollController.hasClients) {
            _scrollController.jumpTo(0);
          }
        },
        onSubmitted: (_) {
          final List<Emoji> results = _searchResults;
          if (_query.isEmpty || results.isEmpty) return;

          _select(results.first);
        },
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: theme.colorScheme.surfaceContainerLowest,
          hintText: l10n.emojiSearchHint,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 10,
          ),
          suffixIcon: Icon(
            Icons.search,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );

    final Widget categoryRail = Container(
      width: 48,
      color: theme.colorScheme.surfaceContainerLow,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        children: [
          for (final _EmojiSection section in sections)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: IconButton(
                tooltip: _categoryLabel(l10n, section.category),
                iconSize: 20,
                isSelected:
                    _query.isEmpty && _activeCategory == section.category,
                style: IconButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                selectedIcon: Icon(
                  _categoryIcon(section.category),
                  color: theme.colorScheme.onSurface,
                ),
                icon: Icon(_categoryIcon(section.category)),
                onPressed: () => _jumpTo(section.category),
              ),
            ),
        ],
      ),
    );

    final Widget grid = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _columns = max(
          1,
          ((constraints.maxWidth - _gridPadding * 2) / _cellSize).floor(),
        );
        final List<Emoji> results = _query.isEmpty ? <Emoji>[] : _searchResults;

        return CustomScrollView(
          controller: _scrollController,
          slivers: [
            if (_query.isNotEmpty) ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: _gridPadding),
                sliver: SliverToBoxAdapter(
                  child: _buildHeader(theme, l10n.emojiSearchResults),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: _gridPadding),
                sliver: _buildGrid(results),
              ),
            ] else
              for (final _EmojiSection section in sections) ...[
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: _gridPadding),
                  sliver: SliverToBoxAdapter(
                    child: _buildHeader(
                      theme,
                      _categoryLabel(l10n, section.category),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: _gridPadding),
                  sliver: _buildGrid(section.emojis),
                ),
              ],
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
          ],
        );
      },
    );

    final Widget footer = Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: theme.colorScheme.surfaceContainerLow,
      child: ValueListenableBuilder<Emoji?>(
        valueListenable: _hovered,
        builder: (BuildContext context, Emoji? emoji, _) {
          if (emoji == null) return const SizedBox.shrink();

          return Row(
            children: [
              Text(
                emoji.emoji,
                style: const TextStyle(fontSize: 26, fontFamily: 'Twemoji'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  ':${EmojiShortcodes.shortcodeFor(emoji.emoji) ?? emoji.name.toLowerCase().replaceAll(' ', '_')}:',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      },
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        elevation: 12,
        shadowColor: Colors.black,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            search,
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  categoryRail,
                  Expanded(child: grid),
                ],
              ),
            ),
            footer,
          ],
        ),
      ),
    );
  }
}

class _EmojiCell extends StatelessWidget {
  final Emoji emoji;
  final VoidCallback onTap;
  final ValueChanged<bool> onHover;

  const _EmojiCell({
    required this.emoji,
    required this.onTap,
    required this.onHover,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.all(2),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        hoverColor: theme.colorScheme.surfaceContainerHighest,
        onTap: onTap,
        onHover: onHover,
        child: Center(
          child: Text(
            emoji.emoji,
            style: const TextStyle(fontSize: 28, fontFamily: 'Twemoji'),
          ),
        ),
      ),
    );
  }
}
