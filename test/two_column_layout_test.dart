// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const mainKey = ValueKey('main');

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  setUp(() => AppSettings.chatListWidth.setItem(0));

  Future<void> pumpLayout(
    WidgetTester tester, {
    double windowWidth = 1400,
    bool resizable = true,
    TextDirection textDirection = TextDirection.ltr,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(windowWidth, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: textDirection,
          child: TwoColumnLayout(
            key: UniqueKey(),
            resizable: resizable,
            mainView: const SizedBox.expand(key: mainKey),
            sideView: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  double listWidth(WidgetTester tester) =>
      tester.getSize(find.byKey(mainKey)).width - FluffyThemes.navRailWidth;

  Future<void> dragDivider(WidgetTester tester, double dx) async {
    final rect = tester.getRect(find.byKey(mainKey));
    final x = rect.left == 0 ? rect.right + 1 : rect.left - 1;
    await tester.dragFrom(Offset(x, 400), Offset(dx, 0));
    await tester.pumpAndSettle();
  }

  testWidgets('Dragging the divider resizes and stores the width', (
    tester,
  ) async {
    await pumpLayout(tester);
    final initial = listWidth(tester);
    expect(initial, FluffyThemes.sidebarWidth);

    await dragDivider(tester, 60);
    expect(listWidth(tester), initial + 60);
    expect(AppSettings.chatListWidth.value, initial + 60);

    // A new layout restores the width
    await pumpLayout(tester);
    expect(listWidth(tester), initial + 60);
  });

  testWidgets('The width is limited', (tester) async {
    await pumpLayout(tester);
    await dragDivider(tester, 900);
    expect(listWidth(tester), FluffyThemes.maxSidebarWidth);

    // Small windows keep enough space for the chat
    await pumpLayout(tester, windowWidth: 900);
    expect(
      listWidth(tester),
      900 - FluffyThemes.navRailWidth - FluffyThemes.columnWidth,
    );

    await pumpLayout(tester);
    await dragDivider(tester, -450);
    expect(listWidth(tester), FluffyThemes.minSidebarWidth);
  });

  testWidgets('Double tap resets the width', (tester) async {
    await AppSettings.chatListWidth.setItem(420);
    await pumpLayout(tester);
    expect(listWidth(tester), 420);

    final position = Offset(tester.getRect(find.byKey(mainKey)).right + 1, 400);
    await tester.tapAt(position);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(position);
    await tester.pumpAndSettle();
    expect(listWidth(tester), FluffyThemes.sidebarWidth);
    expect(AppSettings.chatListWidth.value, 0);
  });

  testWidgets('Dragging is mirrored in RTL', (tester) async {
    await pumpLayout(tester, textDirection: TextDirection.rtl);
    final initial = listWidth(tester);
    await dragDivider(tester, -60);
    expect(listWidth(tester), initial + 60);
  });

  testWidgets('Not resizable layouts ignore drags and the stored width', (
    tester,
  ) async {
    await AppSettings.chatListWidth.setItem(420);
    await pumpLayout(tester, resizable: false);
    await dragDivider(tester, 60);
    expect(listWidth(tester), FluffyThemes.sidebarWidth);
  });
}
