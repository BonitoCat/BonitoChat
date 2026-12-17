// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/call/screen_share_picker.dart';
import 'package:fluffychat/pages/call/screen_share_quality.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  test('Full HD with 30 fps is the default', () {
    final quality = ScreenShareQuality.load();
    expect(quality.height, 1080);
    expect(quality.frameRate, 30);
    expect(quality.maxBitrate, 6000 * 1000);
  });

  test('The scale keeps the aspect ratio and never enlarges', () {
    const fullHd = ScreenShareQuality();
    expect(fullHd.scaleDownFor(const Size(3840, 2160)), 2);
    expect(fullHd.scaleDownFor(const Size(1920, 1080)), 1);
    expect(fullHd.scaleDownFor(const Size(1280, 720)), 1);
    expect(fullHd.scaleDownFor(const Size(2160, 3840)), 2);
    expect(fullHd.scaleDownFor(Size.zero), 1);
    expect(
      const ScreenShareQuality(
        height: ScreenShareQuality.originalHeight,
      ).scaleDownFor(const Size(3840, 2160)),
      1,
    );
  });

  for (final width in [1000.0, 500.0]) {
    testWidgets('The chosen quality is shared and stored at width $width', (
      tester,
    ) async {
      await const ScreenShareQuality().save();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 640);
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('FlutterWebRTC.Method'),
        (call) async => switch (call.method) {
          'getDesktopSources' => {
            'sources': [
              {
                'id': '1',
                'name': 'Screen 1',
                'type': 'screen',
                'thumbnailSize': {'width': 0, 'height': 0},
              },
            ],
          },
          'updateDesktopSources' => {'result': true},
          _ => null,
        },
      );

      ScreenShareSelection? selection;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => selection = await ScreenSharePicker.show(
                context,
                isSharing: true,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('1080p'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('720p').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 fps'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('60 fps').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.screen_share_outlined));
      await tester.pumpAndSettle();

      expect(selection?.options?.maxFrameRate, 60);
      expect(selection?.publishOptions?.screenShareEncoding?.maxFramerate, 60);
      expect(selection?.quality?.height, 720);
      expect(ScreenShareQuality.load().height, 720);
      expect(ScreenShareQuality.load().frameRate, 60);
    });
  }
}
