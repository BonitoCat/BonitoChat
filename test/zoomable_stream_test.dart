// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/call/zoomable_stream.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late int taps;
  late double density;

  Future<void> pumpStream(WidgetTester tester, {Size? size}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size ?? const Size(800, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: ZoomableStream(
          onTap: () => taps++,
          builder: (context, value) {
            density = value;
            return const ColoredBox(color: Colors.red);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    taps = 0;
    density = 0;
  });

  Matrix4 transform(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value;

  double scale(WidgetTester tester) => transform(tester).getMaxScaleOnAxis();

  Future<void> doubleTap(WidgetTester tester, Offset position) async {
    await tester.tapAt(position);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(position);
    await tester.pumpAndSettle();
  }

  testWidgets('The mouse wheel zooms', (tester) async {
    await pumpStream(tester);
    expect(scale(tester), 1);
    expect(density, 1);

    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    mouse.hover(const Offset(400, 300));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -200)));
    await tester.pumpAndSettle();
    expect(scale(tester), greaterThan(1.5));
    expect(density, greaterThan(1));

    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 2000)));
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
    expect(density, 1);
  });

  testWidgets('Pinching zooms', (tester) async {
    await pumpStream(tester);
    final a = await tester.startGesture(const Offset(390, 300));
    final b = await tester.startGesture(const Offset(410, 300), pointer: 8);
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(-10, 0));
      await b.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(scale(tester), greaterThan(1.5));
  });

  testWidgets('A double tap zooms in at its position and out again', (
    tester,
  ) async {
    await pumpStream(tester);
    const position = Offset(200, 150);
    await doubleTap(tester, position);
    expect(scale(tester), ZoomableStream.doubleTapScale);
    // The tapped point stays where it is
    expect(MatrixUtils.transformPoint(transform(tester), position), position);
    expect(taps, 0);

    // Taps must not change the layout while zoomed in
    await tester.tapAt(position);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(taps, 0);

    await doubleTap(tester, position);
    expect(scale(tester), 1);
    await tester.tapAt(position);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(taps, 1);
  });

  testWidgets('The button resets the zoom', (tester) async {
    await pumpStream(tester);
    expect(find.byType(StreamActionButton), findsNothing);
    await doubleTap(tester, const Offset(200, 150));
    await tester.tap(find.byType(StreamActionButton));
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
    expect(find.byType(StreamActionButton), findsNothing);
  });

  testWidgets('Rotating the device keeps the video inside', (tester) async {
    await pumpStream(tester);
    await doubleTap(tester, const Offset(790, 590));
    await pumpStream(tester, size: const Size(600, 800));
    final rect = MatrixUtils.transformRect(
      transform(tester),
      const Rect.fromLTWH(0, 0, 600, 800),
    );
    expect(scale(tester), ZoomableStream.doubleTapScale);
    expect(rect.right, greaterThanOrEqualTo(599.9));
    expect(rect.bottom, greaterThanOrEqualTo(799.9));
    expect(rect.left, lessThanOrEqualTo(0));
  });
}
