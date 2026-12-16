// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

class TwoColumnLayout extends StatefulWidget {
  final Widget mainView;
  final Widget sideView;
  final bool hasNavigationRail;

  /// Whether the user can drag the divider to change the width of [mainView].
  /// The width is stored in [AppSettings.chatListWidth].
  final bool resizable;

  const TwoColumnLayout({
    super.key,
    required this.mainView,
    required this.sideView,
    this.hasNavigationRail = true,
    this.resizable = false,
  });

  @override
  State<TwoColumnLayout> createState() => _TwoColumnLayoutState();
}

class _TwoColumnLayoutState extends State<TwoColumnLayout> {
  static const double _dividerWidth = 1.0;

  // The handle mostly overlaps the side view, to not cover the scrollbar of
  // the main view.
  static const double _handleWidth = 8.0;
  static const double _handleMainViewOverlap = 2.0;

  /// The width chosen by the user or null for the default width.
  double? _customWidth;

  double _dragStartX = 0;
  double _dragStartWidth = 0;
  bool _hovered = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    if (widget.resizable) {
      final storedWidth = AppSettings.chatListWidth.value;
      if (storedWidth > 0) _customWidth = storedWidth;
    }
  }

  double get _railWidth =>
      widget.hasNavigationRail ? FluffyThemes.navRailWidth : 0;

  double _clampWidth(double width) {
    // Always leave enough space for the side view in small windows.
    final available =
        MediaQuery.sizeOf(context).width -
        _railWidth -
        FluffyThemes.columnWidth;
    final maxWidth = available.clamp(
      FluffyThemes.minSidebarWidth,
      FluffyThemes.maxSidebarWidth,
    );
    return width.clamp(FluffyThemes.minSidebarWidth, maxWidth);
  }

  double get _width {
    final customWidth = _customWidth;
    return customWidth == null
        ? FluffyThemes.sidebarWidth
        : _clampWidth(customWidth);
  }

  void _onDragStart(DragStartDetails details) => setState(() {
    _dragging = true;
    _dragStartX = details.globalPosition.dx;
    _dragStartWidth = _width;
  });

  void _onDragUpdate(DragUpdateDetails details) {
    final delta = details.globalPosition.dx - _dragStartX;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    setState(() {
      _customWidth = _clampWidth(_dragStartWidth + (isRtl ? -delta : delta));
    });
  }

  void _onDragEnd() {
    setState(() => _dragging = false);
    final customWidth = _customWidth;
    if (customWidth != null) AppSettings.chatListWidth.setItem(customWidth);
  }

  void _resetWidth() {
    setState(() => _customWidth = null);
    AppSettings.chatListWidth.setItem(0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mainViewWidth = _width + _railWidth;

    return ScaffoldMessenger(
      child: Scaffold(
        body: Stack(
          children: [
            Row(
              children: [
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: const BoxDecoration(),
                  width: mainViewWidth,
                  child: widget.mainView,
                ),
                Container(
                  width: _dividerWidth,
                  color: _hovered || _dragging
                      ? theme.colorScheme.primary
                      : FluffyThemes.isCompact
                      ? theme.colorScheme.outlineVariant
                      : theme.dividerColor,
                ),
                Expanded(child: ClipRRect(child: widget.sideView)),
              ],
            ),
            if (widget.resizable)
              PositionedDirectional(
                top: 0,
                bottom: 0,
                start: mainViewWidth - _handleMainViewOverlap,
                width: _handleWidth,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  onEnter: (_) => setState(() => _hovered = true),
                  onExit: (_) => setState(() => _hovered = false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragStart: _onDragStart,
                    onHorizontalDragUpdate: _onDragUpdate,
                    onHorizontalDragEnd: (_) => _onDragEnd(),
                    onHorizontalDragCancel: () {
                      if (_dragging) _onDragEnd();
                    },
                    onDoubleTap: _resetWidth,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
